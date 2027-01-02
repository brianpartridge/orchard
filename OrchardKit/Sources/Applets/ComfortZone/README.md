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
  | The dashboard | A home is chosen | The zones of the chosen home (*The dashboard*) |

  **The chosen home** is the home in `selection.v1` when HomeKit has it, then the primary home, then the first home. An update keeps the home on screen while it exists; when it goes, the root chooses again by the same rule. **The home menu**, at the leading end of the toolbar, is a `Picker` of the homes in HomeKit's order, labeled with the chosen home's name and `house`. Each change of home saves `selection.v1`, so it opens again after a relaunch. The rules are a copy of HomeKit Browser's root, as plan 0003 says.

  The root also runs each apply to a zone, and shows the alert when an accessory did not change (*Applying*).

- **The dashboard** (`Dashboard/`, `DashboardFeature`), the design of the old app's `DashboardView.swift`, `DashboardZoneRow.swift` and `DashboardCard.swift`.

  - The zones that have a card: the favorites first, then the other zones, each in `localizedStandardCompare` order of their names, then by id. With none, "Nothing to Show", "No zone in this home has climate, lights, valves, or locks."
  - **A zone's row** has a header with a chevron, `square.stack.3d.up`, the zone's name, and a warning when units heat and cool at once, then the zone's presets menu (*Presets*) and its star (*Favorites*). A tap on the header expands or collapses the zone. A collapsed zone shows a small tinted icon for each card, and a tap on one expands the zone. An expanded zone shows the full cards (*Zones*) in a row that scrolls sideways.
  - **Expanded zones** are saved at each change as `expandedZones.v1`, and open again after a relaunch.
  - **Live values.** A row that comes on screen watches its cards' characteristics through `\.homeKit`, with the zone's id as the cancel id, and its cards change with each value. A row that leaves the screen stops its watch. When an update of the home changes the characteristics of a zone on screen, its watch starts again. Another home stops every watch of the old one.
  - **Refresh**, at the trailing end of the toolbar, in every build, reads each characteristic of the zones on screen again with `readValue(_:)`, at the same time, and shows the values. A read that fails is logged by id, and the old value stays. A value that a watch changes while the reads run is newer than the read, so it stays too. The button is off while a refresh runs.
  - Each card and icon has an accessibility label with its summary, such as "Lights, 2 of 5 on". Fonts are text styles, and a card grows with its text instead of cutting it, so the list holds at the largest Dynamic Type size. Colors and fonts come from `DesignSystem`, named for what they mean, such as `heating`.
  - A tap on a card of an expanded zone opens its sheet. A tap on an icon of a collapsed zone only expands the zone. The dashboard's sheets are one `@Presents` destination, `DashboardDestination`.

- **The sheet of a card** (`Sheets/`, `CardSheetFeature`), the design of the old app's `DashboardExpandedViews.swift`. It is titled "<card> · <zone>", such as "Lights · Downstairs", and Done closes it.

  - At the top, the card's summary, as the old `DashboardSummaryHeader` showed it: the symbol, the large value, the climate's mode, the lines under the value, and the warning. The climate card's sheet and the lights card's sheet then have Configure, with `slider.horizontal.3`, which opens the climate sheet or the lights sheet over it. Then each section of the card (*Zones*) that has an accessory, with its count, such as "On (2)", and each accessory with its symbol. A climate accessory also says what it does, such as "Heating · Fan on".
  - **Live values.** The sheet starts with the dashboard's values, then watches its card's characteristics through `\.homeKit` while it is open, with its own cancel id, so closing it stops only its watch and the row keeps its own. The hub shares HomeKit's notifications between the two. An accessory moves between sections when its value changes. The dashboard gives the sheet the reads that it kept of each refresh, also one that started before the sheet opened, and the sheet keeps each value that its own watch changed while the refresh ran.
  - An update of the home gives the sheet its zone again, and its watch starts again when the characteristics changed. When the zone or its card is gone, the sheet closes.

- **The climate sheet** (`Climate/`, `ClimateSheetFeature`), the design of the old app's `ClimateControlSheet.swift`. It is titled "Climate · <zone>", with the text "Choose a configuration to apply to all applicable accessories in <zone>.", a grid of the six configurations (*Climate*), each with its symbol and tint, the settings of the chosen one under "Parameters", and Applies to.

  - A configuration that does not fit the zone is dimmed and cannot be chosen. The sheet opens on Fans Only when it fits, else on the first that fits, with its defaults. Each choice of another configuration sets its defaults.
  - The settings show only when the configuration uses them: "Target" for Cool, Heat (Oil) and Heat (Electric); "Heat pump target" and "Radiator target" for Heat (Both); "Fan speed", a segmented picker of the speeds that the configuration offers, when it uses the fan; and Oscillate, when it uses the fan and a fan of the zone has a swing mode. A target shows in the device's unit with no decimals, such as "72°F", and its − and + buttons step it 1 degree in that unit. VoiceOver reads a target as one value that swipes up and down adjust.
  - Applies to lists each accessory that the chosen configuration changes, with its kind and symbol: Radiator (`thermometer.medium`), Heat pump (`thermometer.and.liquid.waves`) or Fan (`fan`). These are the accessories with a write in the plan, so a fan alone is not listed for Cool. The old list had every climate accessory.
  - Save as Preset, under the settings, keeps the chosen configuration and its settings as a preset (*Presets*). It is off when the configuration does not fit the zone.
  - Cancel closes only the climate sheet, and writes nothing. Apply hands the writes of `ClimatePlan` to the root and closes the climate sheet and the card's sheet under it. Apply is off when the configuration writes nothing, and while an apply to the zone runs.
  - An update of the home gives it its zone again, through the card's sheet.

- **The lights sheet** (`Lights/`, `LightsSheetFeature`), the design of the old app's `LightsControlSheet.swift`. It is titled "Lights · <zone>", with the text "Choose a configuration to apply to all lights in <zone>.", a grid of the modes Off (`lightbulb.slash`), On (`lightbulb.fill`) and Dim (`lightbulb.max`), and Applies to, which lists every light of the zone, with "Dimmable" for each one that has a brightness.

  - It opens on On, with 50 percent. The brightness slider, from 1 to 100 in steps of 1, shows only for Dim, and only when a light of the zone can dim.
  - Save as Preset, under the slider, keeps the mode as a preset (*Presets*). It is off when the zone has no light.
  - Cancel closes only the lights sheet, and writes nothing. Apply hands the writes to the root and closes the lights sheet and the card's sheet under it. Apply is off when the zone has no light, and while an apply to the zone runs.
  - An update of the home gives it its zone again, through the card's sheet.

## Presets

`Presets/` keeps settings under a name, and applies them to any zone that they fit. The design is the old app's `SavePresetButton.swift`, `ConfigurationApplier.swift`, `ConfigurationsManageSheet.swift` and the menu in `DashboardZoneRow.swift`, and Counter's Recently Deleted. Presets are rows of `presets` (*Data kept*), written and read only through the queries of `Persistence/Preset.swift`.

- **Save as Preset** ("Save as Preset…", with `bookmark`) asks for a name in the alert "Save Preset", with the message "Saves these settings as a preset that you can apply to <zone> or any other zone." Save is off while the name has only spaces, and the name is saved without the spaces and line breaks at either end. Cancel saves nothing. After a save, the button says "Saved", with `checkmark`, for 2 seconds of `\.continuousClock`. A climate preset keeps only the fields that its configuration uses, and a lights preset its mode and, for Dim, the brightness. The other fields stay empty. A write that fails is logged with the error's domain and code only, never a name, and the button does not say "Saved". VoiceOver reads the presets menu as "Presets", with the number of presets that fit, "No presets fit <zone>", or "Applying".
- **The presets menu** of a zone shows `bookmark.fill` when a preset fits the zone, else `bookmark`. It lists the presets that fit, in `localizedStandardCompare` order of their names, each with the symbol of its configuration or mode. With none, it says "No presets fit <zone>". Then "Manage Presets…". A climate preset fits when its configuration fits the zone, and a lights preset when the zone has a light. A preset that needs a newer version fits no zone.
- **Manage Presets** (`ManagePresetsFeature`), titled "Presets", is a sheet of the root, so it opens in every state of the root, also with no access: from "Manage Presets…" and from `orchard://comfortzone/presets`. It lists every preset that is not deleted, in `localizedStandardCompare` order of their names, with its symbol, its name and its summary, such as "Climate: Cool · 72°F · fan auto · oscillate", "Climate: Heat (Both) · 70°F · radiator 68°F · fan medium" or "Lights: Dim 40%", with the targets in the device's unit. A preset that needs a newer version says "Needs a newer version", and can still be renamed, deleted and restored. Rename and Delete are swipe actions and in the context menu. Rename asks for a name in the alert "Rename Preset", which starts with the preset's name. Save is off while the name has only spaces, the name is trimmed, and the rename changes only `name` and `updatedAt`. Delete sets `deletedAt`, and asks nothing. With no preset, "No Presets", "Use Save as Preset in a climate or lights sheet to keep the settings for another time." Done closes it.
  - It closes the dashboard's sheets when it opens, because the root's sheet cannot show over them. An apply keeps running. While the alert about accessories that did not change shows, Manage Presets opens when the alert closes, and a new failure waits until Manage Presets closes.
  - **Recently Deleted** (`RecentlyDeletedFeature`), from the trash button, lists each deleted preset, the newest deletion first, then by id, with Restore. With none, "No deleted presets".
  - When the database did not open, it shows "Your presets are safe", "Comfort Zone could not open its data, so it left the data unchanged. In Settings, Data, you can export it, or move the data aside and start empty.", with no trash button, and nothing reads the file.
- **A tap on a preset** hands its writes to the root, as Apply in a sheet does (*Applying*), so the alert names the accessories that did not change. While the zone applies, its menu shows a `ProgressView` and is off.
- The dashboard's list of presets follows the database, so a preset that sync brings from another device shows at once and applies here: a preset names no device and no HomeKit id. The list is a `FetchAll` that the root makes with each dashboard, in the store's dependencies.
- **When the database did not open,** no zone has a presets menu, the sheets have no Save as Preset, Manage Presets says that the presets are safe, and nothing reads the file.

## Favorites

The star at the end of a zone's header makes the zone a favorite, and favorites come first on the dashboard. The design is the star in the old app's `DashboardZoneRow.swift`, and the rules replace its `FavoritesStore.swift`.

- The star is `star.fill`, in `DesignSystem`'s `favorite` color, when the zone is a favorite: a row of `favoriteZones` with the home's name and the zone's name, exactly, has no `deletedAt`. Otherwise it is `star`, in the secondary color. VoiceOver reads it as "Favorite", selected for a favorite.
- A tap on the star stars the zone, or removes the star when the zone is a favorite, with `FavoriteZone.star` and `FavoriteZone.removeStar` (*Data kept*). One transaction reads the rows and writes, so a second quick tap, before the star on screen changes, removes the star again. A write that fails is logged with the error's domain and code only, never a name.
- The dashboard's list of stars is a `FetchAll` of the live rows of every home, which the root makes with each dashboard, in the store's dependencies. It follows the database, so a star from another device shows at once, and the row moves when a write ends. Two rows for one zone are one star.
- A favorite names the home and the zone, not their HomeKit ids. So a zone that is renamed in the Home app loses its star, and a zone of another home with the same name keeps its own.
- **When the database did not open,** no zone has a star, the zones are in name order, and nothing reads the file.

## Zones

`Zones/` turns a home and its values into what the dashboard shows, with pure functions and no state. The dashboard shows the cards and the sheets. The rules copy the old app's `DashboardCellProviders.swift` and `DashboardExpandedViews.swift`.

- `DashboardZones.zones(in:)` gives the zones of a home in HomeKit's order. A zone's rooms are its room ids that the home has, and a room's accessories are its accessory ids that the home has, each in HomeKit's order. An accessory's display name is "<room> - <accessory>". A zone has a card for each kind below that it has, in this order, and a zone with no card is left out. Each card lists the ids of the characteristics that it watches. Devices are found by the kinds of `HomeKitClient`, never by HomeKit's type strings.

  | Card | The zone has it when it has | It watches | It shows | Sheet sections |
  | --- | --- | --- | --- | --- |
  | Climate | A thermostat, fan or ventilation fan service | Each thermostat's current temperature, current heating cooling, target temperature and target heating cooling; each fan's power state, active and current fan state | The average current temperature, the target, the mode, "<n> thermostats · <x>/<n> fans on", the accessories that are on, and "<h> heating · <c> cooling" when the mode is Mixed | Active, Idle |
  | Lights | A lightbulb service with a power state | Each power state | "<x>", "of <n> on", and the lights that are on | On, Off |
  | Valves | A valve service with active | Each active | "<x>", "of <n> open", and the valves that are open | Open, Closed |
  | Locks | A lock mechanism service with a current lock state | Each current lock state | "<x>", "of <n> unlocked" or "all locked", the locks that are unlocked, and "<j> jammed" | Jammed, Unlocked, Locked |

- A value is the newest one from a watch, else the one in the home, read as a number. A light or valve with no value yet is off or closed. A lock state of 1 is locked and 2 is jammed; any other state, or none yet, is unlocked.
- The climate mode is the first of Mixed, Cooling, Heating + Fans, Heating, Fans, Ready to heat, Ready to cool, Standby and Idle that matches. A zone's row warns when it is Mixed. A fan is on when its first power state or active with a value is true, or its current fan state is 2. The target is one value when the targets of the thermostats that are not off are within 1 degree, else a range.
- Temperatures show in the measurement system of `\.locale`, with no decimals, as a weather report shows them.
- A card lists at most 5 names, in `localizedStandardCompare` order, then "+<n> more". A sheet's sections hold every accessory of the card's kind, in name order, and a section with none is left out.
- Tints are meanings, such as `heating` or `warning`. The dashboard gives each one a color from `DesignSystem`.

## Lights

`Lights/` decides what a lights mode does to a zone, with pure functions, as the old app's `LightsControl.swift`.

- `LightsPlan.lights(in:)` gives the lights of a zone: every lightbulb service of its rooms, in `localizedStandardCompare` order of their display names, then by id. A light with a brightness can dim.
- `LightsPlan.writes(for:lights:)` gives the writes of each room as `RoomWrites`, in the order of the rooms' first lights. Off writes power state `false`. On writes power state `true`, then brightness 100. Dim writes power state `true`, then the brightness. A characteristic that a light lacks is skipped, so Dim turns on a light that cannot dim. A mode that this build does not know writes nothing.
- `LightsMode` has the old labels, symbols and tints: Off is `inactive`, On is `lightOn`, and Dim is `lightDimmed`.

## Applying

`Applying/` runs the writes of a plan, and knows nothing about climate or lights.

- `ZoneWriteRunner.run(_:)` writes through `\.homeKitWriter`. Rooms run at the same time, in a task group, and the writes of a room run one after another, in order, so the accessories that share a unit do not race each other. A write that throws is counted for its accessory, and the next write runs, so the other accessories still change. `ApplyResult.failed` lists the display names of the accessories with a write that failed, once each, in `localizedStandardCompare` order. A failed write is logged with its characteristic's id and the error's code, never a name.
- **The root runs it.** A sheet or a presets menu hands the root the zone's id and its writes, through the dashboard. The root runs them in its own effect, with the zone's id as the cancel id, and no action cancels it: not closing a sheet, not choosing another home, not an update of the home. Only closing the applet ends it, and then nothing more is written. While a zone applies, Apply is off for it, also in a sheet that opens again.
- **When an accessory failed,** the root shows the alert "Some Accessories Did Not Change", with the message "These did not answer: <names>." and OK. The names are a list in the words of `\.locale`, such as "Kitchen - Kitchen Light and Kitchen - Pantry Light". A sheet over the root would hide the alert, so while a sheet or another alert is open, the names wait, and the alert shows when it closes, with the names of every apply that ended meanwhile. The alert lists a name once, also when two applies, or two accessories, have it. With no failure, nothing shows, and the cards show the new values from the watches.

## Climate

`Climate/` decides what a climate configuration does to a zone, with pure functions and no state. The rules copy the old app's `ClimateControl.swift`, and `applyDefaults(for:)` and `TemperatureStepper` in `ClimateControlSheet.swift`. The climate sheet uses them.

- **The classifier.** `ClimateClassifier.accessories(in:)` gives the climate accessories of a zone, room by room. In each room: an accessory with a thermostat and a fan (or ventilation fan) is a heat pump. A thermostat alone pairs with the fan alone of the room whose name shares the longest start with it, of at least 3 characters, ignoring case, with spaces and punctuation trimmed. The pair is one heat pump, with the thermostat's id, named by the shared start. A thermostat with no pair is a radiator, and a fan with no pair is a fan alone. A heat pump takes a switch of its room as its fan mode switch: the one whose name shares the longest start of at least 3 characters with a name of the heat pump, else the first whose name has "fan mode", "fanmode" or "fan only". A room lists its heat pumps on one accessory first, then its thermostats alone, then its fans alone.
- **Configurations.** All Off fits any climate accessory; Fans Only a fan alone or a heat pump; Cool and Heat (Electric) a heat pump; Heat (Oil) a radiator; Heat (Both) a radiator and a heat pump. A configuration that this build does not know fits nothing. Fans Only offers Low, Medium and High; Cool, Heat (Electric) and Heat (Both) also offer Auto. Oscillation is offered when a fan of the zone has a swing mode. `FanSpeed` writes 33, 66 or 100 percent, and Auto writes no speed. A configuration that uses the fan with a speed that this build does not know writes nothing.
- **Settings and defaults.** `ClimateSettings` holds the targets in °C, the fan speed and the oscillation. The sheet opens on Fans Only when it fits, else on the first configuration that fits, with 21 °C for both targets, Medium and no oscillation, and then the defaults of that configuration, as the old sheet set them when it appeared. Each choice sets the defaults: Cool sets the target to 72 °F or 22 °C, the fan speed becomes Auto where it is offered, else Low, and oscillation turns on when the configuration uses the fan and the zone has it. A step moves a target 1 degree in the device's unit, from the rounded value. The unit is °C when the measurement system of `\.locale` is metric, else °F, as in the old app.
- **The writes.** `ClimatePlan.writes(for:settings:accessories:)` gives the writes of each room, in the classifier's order, as `RoomWrites`. A room with no write is left out, and a characteristic that an accessory lacks is skipped.

  | Configuration | Radiator | Heat pump | Fan alone |
  | --- | --- | --- | --- |
  | All Off | Thermostat off | Thermostat off, then fan off. Never the fan mode switch. | Fan off |
  | Fans Only | Thermostat off | With a fan mode switch: switch on, then the fan's speed and swing, and nothing to the thermostat. Without one: thermostat off, then fan on. | Fan on |
  | Cool | Thermostat off | Cool with the target, then fan on | Nothing |
  | Heat (Oil) | Heat with the target | Thermostat off, then fan off | Fan off |
  | Heat (Electric) | Thermostat off | Heat with the target, then fan on | Nothing |
  | Heat (Both) | Heat with the radiator target | Heat with the heat pump target, then fan on | Nothing |

  Thermostat off writes only target heating cooling 0, because a write of the target temperature can start some units again. Heat or cool writes target heating cooling 1 or 2, then the target temperature. Fan on writes the target fan state first (1 for Auto, else 0), then, in the service's order, power state on, active 1, the rotation speed unless Auto, and the swing mode. Fan off writes power state off and active 0.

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
| `orchard://comfortzone/presets` | `ComfortZoneRoute.presets` | Manage Presets, in every state of the root. It writes nothing, to the home or to the presets. |

Any other path is not recognized, so the shell shows the "Link not recognized" banner.

## Data kept

Comfort Zone's database is `comfortzone.sqlite` in its sandbox directory (`Persistence/`). It opens in `prepareDependencies(_:)`, the first time something opens the applet, never at app launch, and sets `\.comfortZoneDatabaseStatus`. It first checks an existing file with a read-only connection. A file that is damaged, or has a migration that this build does not know, stays unchanged, and the status is `unavailable`. Each migration runs in its own transaction. Save as Preset, the presets menus, Manage Presets and Recently Deleted use `presets` (*Presets*). The stars use `favoriteZones` (*Favorites*).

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
| `expandedZones.v1` | `{"zoneIDs": ["<UUID>", …]}` | The expanded zones of every home. A value that does not decode moves aside to `__quarantine.expandedZones.v1.<time>`, and every zone starts collapsed. |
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
