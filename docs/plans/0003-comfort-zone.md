# Plan 0003: Comfort Zone

- **Spec:** `docs/specs/0003-comfort-zone.md`
- **Design needed:** no. The applet is new and the spec's visual score is 5, but Brian decided on 2026-12-27 that the current Dashboard screens of the old app are the design. Each screen ticket names the old files that are its design, and starts in Ready. Its PR says what changes on screen (`ui:small`).
- **New dependencies:** None. HomeKit and CloudKit are system frameworks. SQLiteData 1.13.0, which `Package.resolved` already has, brings the database and the sync engine.
- **CloudKit container:** `iCloud.net.brianpartridge.orchard.comfortzone`, for Brian to create. See *Brian's prerequisites*.

This plan has 18 tickets. #252 and #253 add what Comfort Zone needs to `HomeKitClient`: the kinds of services and characteristics, and writes. #254 to #265 are the applet. #266 to #268 copy Counter's backups, sync and account question. #269 adds the decisions of this plan to the agent rules, and Brian starts it.

This plan builds on plan 0001 (#204) and plan 0002 (#207). Both are still open. It names their tickets "#216", "#240" and so on. When those tickets are filed, their issue numbers replace these names. If Brian changes either plan in review, this plan changes before its tickets are filed.

## Approach

### Shape

Four layers:

1. **`HomeKitClient`**, from plan 0002, gets two additions. Each service and characteristic says which kind it is, such as a thermostat or a target temperature, so that the applet finds its devices without HomeKit's constants (#252). A new client, `HomeKitWriter`, writes a characteristic (#253). A lint keeps it in Comfort Zone, so HomeKit Browser still cannot change the home.
2. **The applet `comfortzone`.** Its root follows the homes, as HomeKit Browser's root does. Its dashboard is a list of zones with cards. The logic is pure functions of a `Home` and its values: which cards a zone has, what each card shows, which accessories are radiators, heat pumps and fans, and which writes each configuration makes. Tests run them on an invented home.
3. **Applying.** One runner does the writes for a zone: rooms at the same time, and the writes of a room one after another. It goes on after a write fails, and returns the accessories that failed. It runs in the root, so closing a sheet never stops it.
4. **Its database.** `presets` and `favoriteZones`, in schema version 1, sync with the applet's own container. The backups, the sync engine and the question after an account change are copies of Counter's, from plan 0001.

### The source code

The old app is in `brianpartridge/homekitbrowser`, at commit `65dbe8ea648a0a7f63e49b54e9f46a67143b55b1`, as spec 0002 says. `pear-robot` can read it. Read a file with:

```
gh api -H "Accept: application/vnd.github.raw" "repos/brianpartridge/homekitbrowser/contents/HomeKitBrowser/<file>?ref=65dbe8ea648a0a7f63e49b54e9f46a67143b55b1"
```

| Old file in `HomeKitBrowser/` | What it holds | Goes to |
| --- | --- | --- |
| `DashboardCellProviders.swift`, `HomeKitExtensions.swift` | Which cards a zone has, what each card shows, the climate mode and its warning | `Zones/` (#257), the cards (#258) |
| `DashboardView.swift`, `DashboardZoneRow.swift`, `DashboardCard.swift`, `ExpandedStore.swift` | The list and its order, a zone's row, the two sizes of a card, the expanded zones | `Dashboard/` (#258), the presets menu (#263), the star (#265) |
| `DashboardExpandedViews.swift` | The sheet of each card | `Zones/` (#257), `Sheets/` (#259) |
| `ClimateControl.swift` | The classifier, the configurations, fan speeds, units, the writes, the rooms | `Climate/` (#260), the runner (#261) |
| `ClimateControlSheet.swift` | The climate sheet and its defaults | `Climate/` (#260, #262) |
| `LightsControl.swift`, `LightsControlSheet.swift` | The lights modes, their writes, the sheet | `Lights/` (#261) |
| `SavedConfiguration.swift`, `ConfigurationStore.swift`, `FavoritesStore.swift` | Presets and favorites, kept in iCloud key-value storage | `Persistence/` (#255) |
| `ConfigurationApplier.swift`, `SavePresetButton.swift` | Which presets fit a zone, and Save as Preset | `Presets/` (#263) |
| `ConfigurationsManageSheet.swift` | Manage Presets | `Presets/` (#264) |
| `HomeKitStore.swift` | `refreshAllSubscribed()` | The Refresh button (#258) |

`ConfigurationIntents.swift` is Shortcuts and Siri, a non-goal. It is not copied.

What changes in the copy:

- HomeKit's classes become `HomeKitClient`'s values. A test of a type, such as `serviceType == HMServiceTypeThermostat`, becomes a test of its kind (#252).
- `store.subscribe` in `onAppear` becomes a `watch` effect with a cancel id.
- The two stores in iCloud key-value storage become tables that sync, with soft deletes.
- `UserDefaults.standard` becomes `expandedZones.v1` in `\.keyValueStore`. `Locale.current` becomes `\.locale`.
- The two seconds of "Saved" come from `\.continuousClock`, not `Task.sleep`.
- A write that fails is no longer hidden (*Applying*).
- Refresh is in every build, not only in Debug.
- Fixed font sizes become text styles, and colors come from `DesignSystem`.
- The card providers with `AnyView` become TCA features and views. Nothing in the applet uses `AnyView`.
- The old app logs names with `privacy: .public`. Orchard logs no names (*Names stay private*).

### HomeKitClient: kinds and writes (#252, #253)

**Kinds (#252).** `Service` gets `kind: ServiceKind?`, and `Characteristic` gets `kind: CharacteristicKind?`. Each is `nil` for a type that Comfort Zone does not use, and in a snapshot of HomeKit Browser. The live backend sets them from HomeKit's constants, so no code writes a HomeKit type string by hand. The in-memory backend and the tests set them directly.

| Kind | Cases, from HomeKit's constants |
| --- | --- |
| `ServiceKind` | `thermostat` (`HMServiceTypeThermostat`), `fan` (`HMServiceTypeFan`), `ventilationFan` (`HMServiceTypeVentilationFan`), `switch` (`HMServiceTypeSwitch`), `lightbulb` (`HMServiceTypeLightbulb`), `valve` (`HMServiceTypeValve`), `lockMechanism` (`HMServiceTypeLockMechanism`) |
| `CharacteristicKind` | `powerState`, `active`, `brightness`, `currentTemperature`, `targetTemperature`, `currentHeatingCooling`, `targetHeatingCooling`, `rotationSpeed`, `swingMode`, `targetFanState`, `currentFanState` and `currentLockMechanismState`, each from its `HMCharacteristicType…` constant |

These are the types that the old Dashboard files test.

**Writes (#253).** `HomeKitWriter` is a `@DependencyClient` behind `\.homeKitWriter`, beside `\.homeKit`. Its test value fails a test that uses it without an override.

| Addition | Contract |
| --- | --- |
| `HomeKitWriter.write(_ id: UUID, _ value: CharacteristicWrite) async throws` | Writes one characteristic. It throws `HomeKitWriteError` when HomeKit refuses or the accessory does not answer. |
| `CharacteristicWrite` | `bool(Bool)`, `int(Int)` or `double(Double)`: the Swift values that the old app writes |
| `HomeKitWriteError` | `unknownCharacteristic`, or `failed(code: Int)` with HomeKit's error code. It holds no name and no HomeKit type. |
| `HomeKitBackend.write` | The hub's way to the backend. The live backend gives HomeKit an `NSNumber`, as Swift's bridging did in the old app, and calls `HMCharacteristic.writeValue(_:)`. |

- After a write succeeds, the hub gives the new value to the watchers of that characteristic, as `CharacteristicValue(homeKitValue:)` of the `NSNumber`. So the dashboard shows the change even when HomeKit sends no notification for Orchard's own write.
- A write that fails is logged with the id and the code.
- A write starts the backend if nothing has, as the first `homes()` does. In practice the applet has called `homes()` first.
- `Scripts/lint-sandbox.sh` fails when `HomeKitWriter` or `homeKitWriter` appears in Swift outside `OrchardKit/Sources/HomeKitClient`, `OrchardKit/Sources/Applets/ComfortZone`, `OrchardKit/Tests/HomeKitClientTests` and `OrchardKit/Tests/ComfortZoneAppletTests`. Plan 0002 proves that HomeKit Browser changes nothing with "no write call in `HomeKitClient`". This lint keeps that proof true.

### The applet

The id is `comfortzone`. The module is `OrchardKit/Sources/Applets/ComfortZone`, with the target and type `ComfortZoneApplet`. The tile is "Comfort Zone", with the symbol `sofa.fill` and the tint `.green`. It runs on all three platforms. It has no notification budget and no background task. It syncs from #267. It depends on `AppletKit`, `Platform`, `DesignSystem`, `HomeKitClient`, TCA and SQLiteData.

| Folder | What |
| --- | --- |
| `Root/` | The homes, the states, the home menu, the effect of the runner, the failure alert, the account question |
| `Zones/` | The zones of a home, their cards, what each card and sheet shows (pure) |
| `Dashboard/` | The list of zones, a zone's row, the cards |
| `Sheets/` | The sheet of each card |
| `Climate/` | The classifier, the configurations and their writes (pure), and the climate sheet |
| `Lights/` | The lights modes and their writes (pure), and the lights sheet |
| `Applying/` | The runner and its result |
| `Presets/` | Save as Preset, the presets menu, Manage Presets, Recently Deleted |
| `Persistence/` | The database, its migrations, presets and favorites, backups |
| `Sync/` | The sync engine, its delegate and its client |

**Root (#256).** The states and rules of HomeKit Browser's root in plan 0002, copied into this module with this applet's words:

| State | When | On screen |
| --- | --- | --- |
| Loading | No update yet | A `ProgressView` with "Loading…" |
| No access | `denied` or `restricted` | `EmptyState`: "No Access to Home Data", "Comfort Zone needs access to your Home data to show your zones. You can allow it in Settings.", and the button "Open Settings", which calls `openAppSettings()` |
| No homes | `authorized` with no home | `EmptyState`: "No Homes", "Homes that you add in the Home app show here." |
| The dashboard | A home is chosen | The zones of the chosen home |

- The `.task` of the root view reads `homes()` until the view goes. Nothing reads it earlier, so launching Orchard never asks for the Home permission.
- **The chosen home** is the home in `selection.v1` when the update has it, then the primary home, then the first home. An update keeps it while it exists. Each change saves `selection.v1`, `{"homeID": "<UUID>"}`, through `\.keyValueStore`. A value that does not decode moves aside, and the primary home opens.
- **Toolbar.** The home menu is a `Picker` of the homes, in HomeKit's order, at `.navigation`. Its label is the chosen home's name with `house`. Refresh is at `.primaryAction` (#258). The title is "Comfort Zone". #197 decides how the shell's Close button and a control at the top left share the corner. This plan does not work around it.

**Zones (#257).** `DashboardZones.zones(in: Home) -> [DashboardZone]` is pure.

- A zone's rooms are its `roomIDs`, found in `home.rooms`, in HomeKit's order. A room's accessories are its `accessoryIDs`, found in `home.accessories`, in HomeKit's order. A missing id is left out.
- An accessory's display name is "<room> - <accessory>", as in the old app.
- A zone has a card for each kind in the table that it has, in this order. A zone with no card is left out.

| Card | The zone has it when it has | The card watches | The card shows | Sheet sections |
| --- | --- | --- | --- | --- |
| Climate | A thermostat, fan or ventilation fan service | Current temperature, target temperature, current and target heating cooling of each thermostat. Power state, active and current fan state of each fan. | The average current temperature, the target, the mode, "<n> thermostats · <x>/<n> fans on", the accessories that are on, and "<h> heating · <c> cooling" when one unit heats while another cools | Active, Idle |
| Lights | A lightbulb service with a power state | Each power state | "<x>", "of <n> on", and the lights that are on | On, Off |
| Valves | A valve service with active | Each active | "<x>", "of <n> open", and the valves that are open | Open, Closed |
| Locks | A lock mechanism service with a current lock state | Each current lock state | "<x>", "of <n> unlocked" or "all locked", the locks that are unlocked, and "<j> jammed" | Jammed, Unlocked, Locked |

- A card lists at most 5 names, then "+<n> more". Names are in `localizedStandardCompare` order.
- The climate mode copies `ClimateCellView.mode`: Mixed, Cooling, Heating + Fans, Heating, Fans, Ready to heat, Ready to cool, Standby or Idle, with its symbol and tint. The target is one value when the targets of the thermostats that are not off are within 1 degree, else a range, as `targetText` does.
- A fan is on when its first power state or active is true, or its current fan state is 2, in the service's order, as `fanOnState` does.
- A zone's row shows a warning when its climate mode is Mixed.
- A lock state of 1 is locked, and 2 is jammed. Any other state, or none yet, counts as unlocked, on the card and in the sheet. The old card counts it so. The old sheet left it out, and the spec asks for every accessory.
- A value is the newest one from a watch, else the characteristic's `value`. A Boolean or a number is read from `CharacteristicValue.number`.
- Temperatures show in the unit of the device: the measurement system of `\.locale`, with no decimals, as `usage: .weather` shows them.

**Dashboard (#258).**

- Zones are in name order (`localizedStandardCompare`, then id). #265 puts favorites first.
- A zone's row has a chevron, `square.stack.3d.up`, the name and the warning, then the presets menu (#263) and the star (#265). A tap on the header expands or collapses the zone.
- A collapsed zone shows a small tinted icon for each card. A tap on one expands the zone. An expanded zone shows the full cards in a row that scrolls sideways. A tap on a card opens its sheet (#259).
- The expanded zones are `expandedZones.v1`, `{"zoneIDs": ["<UUID>", …]}`, in `\.keyValueStore`, saved at each change. A value that does not decode moves aside, and every zone starts collapsed.
- **Live values.** A zone's row that appears starts a `watch` of its cards' characteristics, with the zone's id as the cancel id. A row that disappears cancels it. When an update of the home changes the ids of a zone on screen, its watch starts again.
- **Refresh** reads each characteristic of the zones on screen again with `readValue(_:)`, and shows the values. A read that fails is logged by id, and the old value stays. The button is off while a refresh runs.
- With no zone to show, `EmptyState`: "Nothing to Show", "No zone in this home has climate, lights, valves, or locks."
- Every card and icon has an accessibility label with its summary, such as "Lights, 2 of 5 on". Fonts are text styles, so the list holds at the largest Dynamic Type size. A card grows with its text instead of cutting it.
- New colors and fonts go in `DesignSystem`, named for what they mean, such as `.heating`, not for the color.

**Sheets (#259).** A tap on a card opens a sheet: the summary at the top, as `DashboardSummaryHeader` shows it, then the sections of the table above, each with its count, and each accessory with its symbol. The sheet watches its card's characteristics while it is open, with its own cancel id. The hub shares the notifications with the row. The title is "<card> · <zone>", and Done closes the sheet. #261 and #262 add Configure to the lights sheet and the climate sheet.

### Climate (#260, #262)

**The classifier.** `ClimateClassifier.accessories(in: DashboardZone) -> [ClimateAccessory]` copies `ClimateAccessoryClassifier.classify` unchanged. For each room, in order:

- An accessory with a thermostat and a fan is a heat pump.
- A thermostat alone pairs with a fan alone of the same room when their names share at least 3 characters at the start, after spaces and punctuation are trimmed. The longest shared start wins. The pair is one heat pump, named by the shared start.
- A thermostat with no pair is a radiator. A fan with no pair is a fan alone.
- A heat pump takes a switch of its room as its fan mode switch: the one whose name shares the longest start of at least 3 characters with a name of the heat pump, else the first one whose name has "fan mode", "fanmode" or "fan only".

A `ClimateAccessory` has the accessory's id, its room, its kind, its display name, its thermostat service, its fan service and its fan mode switch.

**Configurations.** `ClimateConfiguration` is a `StoredEnum` (#255): `allOff`, `fansOnly`, `cool`, `heatOil`, `heatElectric` and `heatBoth`, with the old labels, symbols and tints.

| Configuration | Fits when the zone has | Settings |
| --- | --- | --- |
| All Off | Any climate accessory | None |
| Fans Only | A fan alone or a heat pump | Fan speed (Low, Medium, High), oscillation |
| Cool | A heat pump | Target, fan speed (Auto, Low, Medium, High), oscillation |
| Heat (Oil) | A radiator | Target |
| Heat (Electric) | A heat pump | Target, fan speed, oscillation |
| Heat (Both) | A radiator and a heat pump | Heat pump target, radiator target, fan speed, oscillation |

- Oscillation shows only when a fan service of the zone's climate accessories has a swing mode.
- `FanSpeed` is a `StoredEnum` (#255): `auto`, `low` (33 percent), `medium` (66) and `high` (100).
- **The sheet opens** on Fans Only when it fits, else on the first configuration that fits, with 21 °C for both targets, Medium, and no oscillation.
- **Each choice of a configuration** then sets the defaults of the old app. Cool sets the target to 72 °F or 22 °C, in the device's unit. The fan speed becomes Auto where Auto is offered, else Low. Oscillation turns on when the configuration uses the fan and the zone has it.
- A step of a target moves 1 degree in the device's unit, from the rounded value, as `TemperatureStepper` does. Targets are kept in °C.

**The writes.** `ClimatePlan.writes(for:settings:accessories:) -> [RoomWrites]` is pure. It copies `planWrites` and its builders. Each `PlannedWrite` has the characteristic's id, a `CharacteristicWrite`, and the accessory's id and display name. A characteristic that the accessory lacks is skipped.

| Write | Values |
| --- | --- |
| Thermostat off | Target heating cooling `int(0)`, and nothing else |
| Thermostat mode | Target heating cooling `int(1)` for heat or `int(2)` for cool, then target temperature `double(°C)` |
| Fan on | Target fan state first: `int(1)` for Auto, else `int(0)`. Then, in the service's order: power state `bool(true)`, active `int(1)`, rotation speed `double(percent)` unless Auto, and swing mode `int(1)` or `int(0)`. |
| Fan off | Power state `bool(false)` and active `int(0)`, in the service's order |
| Fan mode switch on | The switch's power state `bool(true)` |
| Fan settings only | Rotation speed unless Auto, and swing mode, in the service's order |

| Configuration | Radiator | Heat pump | Fan alone |
| --- | --- | --- | --- |
| All Off | Thermostat off | Thermostat off, then fan off. Never the fan mode switch. | Fan off |
| Fans Only | Thermostat off | With a fan mode switch: switch on, then fan settings only, and nothing to the thermostat. Without one: thermostat off, then fan on. | Fan on |
| Cool | Thermostat off | Thermostat mode cool with the target, then fan on | Nothing |
| Heat (Oil) | Thermostat mode heat with the target | Thermostat off, then fan off | Fan off |
| Heat (Electric) | Thermostat off | Thermostat mode heat with the target, then fan on | Nothing |
| Heat (Both) | Thermostat mode heat with the radiator target | Thermostat mode heat with the heat pump target, then fan on | Nothing |

`RoomWrites` has a room's id and its writes, in the classifier's order of accessories. Each rule from real devices that the spec lists is a test, in #260 and #261.

**The sheet (#262).** Configure in the climate card's sheet opens it over that sheet. It has the old text "Choose a configuration to apply to all applicable accessories in <zone>.", a grid of the six configurations with those that do not fit turned off, the settings that apply, Save as Preset (#263), and "Applies to". Applies to lists each accessory that the chosen configuration changes, with its kind: the accessories that have a write in the plan. Cancel closes the sheet. Apply hands the writes to the root and closes both sheets (*Applying*).

### Lights (#261)

`LightsMode` is a `StoredEnum` (#255): `off`, `on` and `dim`, labeled Off, On and Dim, with the old symbols and tints.

- The lights of a zone are the lightbulb services of its rooms, in display name order, as `LightsController.lightServices` finds them. A light with a brightness can dim.
- Off writes power state `bool(false)`. On writes power state `bool(true)`, then brightness `int(100)` when the light has one. Dim writes power state `bool(true)`, then brightness `int(percent)` when the light has one. So Dim turns on a light that cannot dim.
- The sheet opens on On, with 50 percent. The slider, from 1 to 100 in steps of 1, shows only for Dim, and only when a light of the zone can dim. Applies to lists every light, with "Dimmable" for each one that can. Apply and Save as Preset are off when the zone has no light.
- Configure in the lights card's sheet opens it over that sheet.

### Applying (#261)

`ZoneWriteRunner.run(_ rooms: [RoomWrites]) async -> ApplyResult` writes through `\.homeKitWriter`.

- Rooms run at the same time, in a task group. The writes of a room run one after another, in order.
- A write that throws is counted for its accessory, and the next write runs. So the other accessories still change.
- `ApplyResult.failed` lists the display names of the accessories with a write that failed, once each, in `localizedStandardCompare` order.
- **The root runs it.** A sheet or a presets menu hands the root the zone's id and its writes. The root runs them with the zone's id as the cancel id, and no action cancels it: not closing a sheet, not choosing another home, not an update of the home. Only closing the applet ends it. While a zone applies, its presets menu shows a `ProgressView`, and Apply and the presets menu are off for that zone.
- **When an accessory failed,** the root shows an alert: "Some Accessories Did Not Change", with the message "These did not answer: <names>." and OK. With no failure, nothing shows, and the cards show the new values.

### Presets (#263, #264)

**Save as Preset** is in the climate sheet and the lights sheet. It asks for a name in an alert, with the message "Saves these settings as a preset that you can apply to <zone> or any other zone." Save is off while the name has only spaces, and the name is trimmed. Then the button says "Saved", with `checkmark`, for 2 seconds of `\.continuousClock`. A climate preset keeps only the fields that its configuration uses. A lights preset keeps its mode, and the brightness for Dim. The other fields stay empty.

**What a preset holds.** `Preset.content` is pure:

| Content | When |
| --- | --- |
| Climate | `climateMode` is known, the lights fields are empty, and each field that the configuration uses has a known value |
| Lights | `lightsMode` is known, the climate fields are empty, and Dim has a brightness |
| Needs a newer version | Anything else: a value that this build does not know, an empty field that the mode needs, no mode, or both modes |

A preset that needs a newer version keeps its row as it is. It shows "Needs a newer version", fits no zone, and can still be renamed, deleted and restored. A rename changes only `name` and `updatedAt`.

**The presets menu** of a zone shows `bookmark.fill` when a preset fits the zone, and `bookmark` when none does. It lists:

- The presets that fit the zone, in name order, each with its symbol. A climate preset fits when its configuration fits. A lights preset fits when the zone has a light. A tap applies it (*Applying*).
- With none, the text "No presets fit <zone>".
- Then "Manage Presets…" (#264).

**Manage Presets** is a sheet of the root, so it opens in every state of the root, also with no access.

- Every preset that is not deleted, in name order, with its symbol, its name and its summary, such as "Climate: Cool · 72°F · fan auto · oscillate" or "Lights: Dim 40%". The summary follows `ClimateSetting.summary` and `LightsSetting.summary`.
- Rename and Delete, as swipe actions and in the context menu. Rename asks for a name, as Save does. Delete sets `deletedAt`, with no question, because Recently Deleted can restore it.
- With no preset, `EmptyState`: "No Presets", "Use Save as Preset in a climate or lights sheet to keep the settings for another time."
- A trash button opens **Recently Deleted**: each deleted preset, the newest deletion first, with Restore. With none, "No deleted presets".
- Done closes it. `orchard://comfortzone/presets` opens it.

### Favorites (#265)

- The star of a zone is filled when the zone is a favorite: a row of `favoriteZones` with the home's name and the zone's name, exactly, has no `deletedAt`.
- **Star:** in one transaction, when no row is live, the newest row of that home and zone by `createdAt` gets no `deletedAt` and a new `updatedAt`. With no row at all, a new one.
- **Remove the star:** every live row of that home and zone gets `deletedAt` and `updatedAt`.
- The list shows favorites first, then by name.

### Data

Comfort Zone's database is `comfortzone.sqlite` in its sandbox directory. Version 1 has both tables. The migration is `v1: create presets and favoriteZones`.

```sql
CREATE TABLE "presets" (
  "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
  "name" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
  "climateMode" TEXT,
  "primaryTemperature" REAL,
  "secondaryTemperature" REAL,
  "fanSpeed" TEXT,
  "oscillates" INTEGER,
  "lightsMode" TEXT,
  "brightness" INTEGER,
  "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
  "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
  "deletedAt" TEXT
) STRICT

CREATE TABLE "favoriteZones" (
  "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
  "homeName" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
  "zoneName" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
  "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
  "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
  "deletedAt" TEXT
) STRICT
```

- `climateMode`, `fanSpeed` and `lightsMode` hold the text of a `StoredEnum`. `primaryTemperature` and `secondaryTemperature` are in °C: the heat pump target and the radiator target for Heat (Both), and otherwise the one target in `primaryTemperature`. `oscillates` is 0 or 1. `brightness` is a percent.
- The database opens in `prepareDependencies(_:)`, with the checks of Counter's `CounterDatabase`: a read-only check first, no write to a file that is damaged or has a migration that this build does not know, and each migration in its own transaction.
- When it does not open, the dashboard still works. The presets menus, the stars and Save as Preset are not there, and Manage Presets shows `EmptyState`: "Your presets are safe", "Comfort Zone could not open its data, so it left the data unchanged. In Settings, Data, you can export it, or move the data aside and start empty."

| Store | Kept where | Syncs |
| --- | --- | --- |
| `presets`, `favoriteZones` | `comfortzone.sqlite` | Yes, from #267 |
| `selection.v1`, `expandedZones.v1` | Comfort Zone's key-value suite | No: HomeKit ids are different on each device |
| `Backups/automatic/`, `Backups/account-change/` | The sandbox directory | No |

### Sync (#266 to #268)

Comfort Zone copies Counter's sync from plan 0001 into its own module, as Quotes does. Plan 0001's *How an applet syncs*, *Backups* and *Status rules* apply, with these values:

| | Comfort Zone |
| --- | --- |
| Manifest | `.cloudSync(container: "iCloud.net.brianpartridge.orchard.comfortzone")`, and the note "Your presets and favorite zones come back from iCloud." |
| Synced tables | `presets` and `favoriteZones`, as private tables. Nothing else. |
| Engine | In `\.comfortZoneSync`, made after the migrations and the daily backup, only when the database opened and `\.cloudAccount.isEnabledInThisBuild()` is true. `scopeWillEnd()` stops it. |
| Backups | `Backups/automatic/<day>.sqlite`, the newest 7. A backup is `-empty` when neither table has a row, deleted rows included. |
| Account question | `accountQuestion.v1` in Comfort Zone's suite. The words of #217, with "presets and favorite zones" for "counters", and Comfort Zone for Counter. |
| App | `iCloud.net.brianpartridge.orchard.comfortzone` joins the containers in `App/Orchard.entitlements`. Plan 0001's check fails without it. |
| Record types for Brian | `presets` and `favoriteZones`, with a field for each column and SQLiteData's change time fields |

- The newest edit of each field wins, as in Counter. Two devices that star the same zone make two rows, and the rules of *Favorites* make them one favorite. Two presets with the same name stay two presets.
- A preset from another device fits and applies on this one, because a preset names no device and no HomeKit id.
- Settings, Data shows Comfort Zone's status with no change to `Shell`.

### Names stay private

The names of homes, zones, rooms, accessories and presets are personal data, and the repo is public.

- No log in `HomeKitClient` or the applet has a name. Logs have ids and error codes only.
- Tests use the invented home of *Test home*. Never put a real name, a real id or a screenshot with real names in an issue, a PR or a test.
- The names of homes and zones in `favoriteZones` go only to the user's private iCloud database.

### Test home

`ComfortZoneAppletTests/InventedHome.swift` builds one invented home, "Willow House", with fixed UUIDs and the kinds of #252. #257 adds it, and the later tickets use it. A test of one rule may build a small zone inline.

| Zone | Room | Accessories |
| --- | --- | --- |
| Downstairs | Lounge | "Lounge Heat Pump": a thermostat and a fan, on one accessory, with target fan state, active, rotation speed and swing mode. "Lounge Heat Pump Fan Mode": a switch. |
| Downstairs | Kitchen | "Kitchen Radiator": a thermostat. "Kitchen Light": a lightbulb with brightness. "Pantry Light": a lightbulb with no brightness. |
| Downstairs | Hall | "Hall Mini Split": a thermostat. "Hall Mini Split Fan": a fan with power state and rotation speed. "Fan Only Mode": a switch. |
| Upstairs | Bedroom | "Bedroom Fan": a ventilation fan with power state, rotation speed and swing mode. "Bedside Lamp": a lightbulb with brightness. |
| Upstairs | Study | "Study Radiator": a thermostat. "Desk Fan": a fan with active and rotation speed. |
| Garden | Shed | "Drip Valve" and "Hose Valve": valves |
| Entry | Porch | "Front Door Lock" and "Side Gate Lock": lock mechanisms |
| Attic | Loft | "Loft Sensor": a temperature sensor, so Attic has no card |

So Downstairs has a heat pump whose switch is found by its name, a radiator, and a heat pump made of two accessories whose switch is found by its words. Upstairs has two fans alone and a radiator.

### Privacy manifest

No change. HomeKit data stays on the device. Presets and favorites go only to the user's private CloudKit database, which the developer cannot read, so Apple does not count them as collected. Brian approved that in spec 0001, and spec 0003 names the data. No ticket uses a required reason API: backups use file names, not file dates. `make lint` checks each ticket anyway.

## Assumptions

Brian can change any of these in review.

1. **Kinds come from the live backend** (#252). The applet may not import HomeKit, and the host's SDK has no HomeKit constants, so no code writes a type string by hand.
2. **Writes are their own client,** `HomeKitWriter`, and a lint keeps it in Comfort Zone (#253). So HomeKit Browser keeps its proof that it changes nothing.
3. **A write that succeeds reaches the watchers at once.** The cards change even when HomeKit sends no notification for Orchard's own write.
4. **The tile** is `sofa.fill` in green. The spec names neither.
5. **"The unit of the device"** is the measurement system of the device's locale, as in the old app, and not a thermostat's own display unit.
6. **Apply closes the sheet at once,** and the writes run in the root, where nothing stops them. The old app kept the sheet open with a spinner until the writes ended. A failure shows on the dashboard.
7. **Applies to lists only the accessories that the configuration changes.** The old list had every climate accessory, but the spec says that the user sees which accessories it changes.
8. **Configure is only in the climate and lights sheets,** as the spec says. The old expanded card also had a button that opened the configuration sheet.
9. **A preset keeps only the fields that its configuration uses.** A preset that this build cannot apply shows "Needs a newer version": an unknown value, an empty field that the mode needs, no mode, or both modes.
10. **A lock in an unknown state counts as unlocked,** on the card and in the sheet, as the old card counts it.
11. **Comfort Zone copies code, as plans 0001 and 0002 do:** HomeKit Browser's root rules, and Counter's backups, sync and question. A shared module is under *Later*.
12. **The tile shows from the skeleton,** as each applet's did. "Syncs from its first release" means that sync is in this plan. A preset saved before #267 merges uploads at the first sync.
13. **The root link changes nothing in an open applet,** as in HomeKit Browser. The presets link opens Manage Presets in every state of the root.
14. **When the database does not open, the dashboard still works.** Only presets and stars are off.
15. **Names match exactly,** with case, as in the old app.
16. **The tickets use American spelling,** the rule that #196 adds.

## Open questions

None.

## Brian's prerequisites

**Before the tickets are filed:**

- [ ] Merge plans 0001 (#204) and 0002 (#207), so that their tickets have issue numbers for the blockers here.
- [ ] Add `comfortzone` to the Project's Applet field.

**#269:**

- [ ] Start it in a normal session, because workers may not edit `AGENTS.md` or `.claude/`. It is assigned to you.

**Before you answer the schema question of #267:**

- [ ] In Certificates, Identifiers & Profiles, create the iCloud container `iCloud.net.brianpartridge.orchard.comfortzone`, and assign it to the App ID `net.brianpartridge.orchard`, beside the containers of Counter and Quotes. Without it, Xcode Cloud cannot sign the first build of `main` after #267 merges.
- [ ] Deploy the record types `presets` and `favoriteZones` to Production, as the `release` skill says. The PR stays in draft until you answer.
- [ ] Never reset the Development environment of the container while a device with real data uses it.

**Until #264 merges:**

- [ ] Keep `pear-robot`'s read access to `brianpartridge/homekitbrowser`.

**After #268 ships, on an iPhone, an iPad and the Mac:**

- [ ] Open Comfort Zone before HomeKit Browser: the Home question shows once.
- [ ] Each zone shows its cards. Turn a light on in the Home app: its card changes with no refresh.
- [ ] Apply each configuration to a zone with a radiator and a heat pump, and check each accessory against the table in the spec. After All Off, wait a few minutes: no heat pump starts again.
- [ ] Fans Only on a heat pump with a fan mode switch turns the switch on, and leaves the thermostat alone.
- [ ] Set the lights of a zone off, on, and to a brightness.
- [ ] Unplug an accessory, then apply to its zone: an alert names it, and the others change.
- [ ] Save a preset on the iPhone. After a sync, it is on the Mac, and it applies there.
- [ ] Star a zone on one device: it comes first on the other.
- [ ] Delete a preset, then restore it from Recently Deleted.
- [ ] Open `orchard://comfortzone/presets` from another app: Manage Presets opens, and nothing in the home changes.
- [ ] Sign out of iCloud: no preset and no star goes, and Comfort Zone asks once.

## Tickets

"Owned" marks a PR that changes a code-owned path and needs Brian's approval. Size S means one module and about 200 lines. As in plans 0000 to 0002, "touches persistence" means "creates or changes a stored format, or syncs": #255 makes the tables, #256 adds `selection.v1`, #258 adds `expandedZones.v1`, and #266 to #268 are backups and sync. #263 to #265 read and write rows only through the queries of #255, so they are `low`. `HomeKitClient` is a foundation module beside `Platform`, so #252 and #253 are `high`. #260 and #261 are `high` because a wrong write can start a heat pump again.

| Issue | Title | Size | Risk | Modules | Blocked by | Owned |
| --- | --- | --- | --- | --- | --- | --- |
| #252 | HomeKitClient: kinds of services and characteristics | S | high | HomeKitClient | #240 | no |
| #253 | HomeKitClient: write a characteristic | M | high | HomeKitClient, CI | #238, #240 | yes |
| #254 | Comfort Zone skeleton | M | low | ComfortZoneApplet, AppletRegistry | none | no |
| #255 | Comfort Zone: the presets and favorites tables | M | high | ComfortZoneApplet | #254 | no |
| #256 | Comfort Zone: homes, access and the home menu | M | high | ComfortZoneApplet | #254, #238, #239, #241, #242 | no |
| #257 | Comfort Zone: zones and what their cards show | M | low | ComfortZoneApplet | #252, #256 | no |
| #258 | Comfort Zone: the dashboard | M | high | ComfortZoneApplet, DesignSystem | #256, #257 | no |
| #259 | Comfort Zone: the sheet of each card | M | low | ComfortZoneApplet | #258 | no |
| #260 | Comfort Zone: climate configurations and their writes | M | high | ComfortZoneApplet | #253, #255, #257 | no |
| #261 | Comfort Zone: apply to a zone, and the lights sheet | M | high | ComfortZoneApplet | #253, #255, #259 | no |
| #262 | Comfort Zone: the climate sheet | M | low | ComfortZoneApplet | #259, #260, #261 | no |
| #263 | Comfort Zone: save and apply presets | M | low | ComfortZoneApplet | #255, #261, #262 | no |
| #264 | Comfort Zone: Manage Presets and Recently Deleted | M | low | ComfortZoneApplet | #263 | no |
| #265 | Comfort Zone: favorite zones | S | low | ComfortZoneApplet | #255, #258 | no |
| #266 | Comfort Zone: daily backups | S | high | ComfortZoneApplet | #255, #215 | no |
| #267 | Comfort Zone: sync presets and favorites | M | high | ComfortZoneApplet, App | #266, #212, #213, #214, #216 | no |
| #268 | Comfort Zone: ask after an iCloud account change | S | high | ComfortZoneApplet | #267, #217 | no |
| #269 | Agent rules: Comfort Zone writes to HomeKit and syncs | S | high | AgentRules | #253, #223, #238 | yes |

Priorities: every ticket is P2. The Applet field is `platform` for #252 and #253, `shell` for #269, and `comfortzone` for the rest. #254, #256, #258, #259, #261 to #265 and #268 get `ui:small`, and their Design field says that the old app's screens are the design.

### #252. HomeKitClient: kinds of services and characteristics

- **Summary:** Each service and characteristic says which kind it is, such as a thermostat or a target temperature, for the kinds that Comfort Zone uses. The live backend sets the kind from HomeKit's constants.
- **Acceptance criteria:**
  - [ ] `ServiceKind` and `CharacteristicKind` have the cases of *HomeKitClient: kinds and writes*, are `Sendable`, and build for iOS, Mac Catalyst and the macOS host.
  - [ ] `Service.kind` and `Characteristic.kind` exist and are `nil` by default, so the code of HomeKit Browser and its snapshots compile unchanged.
  - [ ] Behind `#if canImport(HomeKit)`, the live backend sets each kind from HomeKit's constant, and `nil` for every other type. No code writes a HomeKit type string by hand.
  - [ ] An update of the homes keeps the kinds that the backend gave.
- **Test plan:** `HomeKitHubTests`, with the in-memory backend: `anUpdateKeepsTheKinds()`, `aServiceWithNoKindStaysNil()`. The mapping runs only on a device, so it is one dictionary for each kind, with no logic. Brian sees it work in the cards of #258.
- **Notes:**
  - Add each field with a default of `nil` in the public `init`.
  - Read the type tests in `DashboardCellProviders.swift` and `ClimateControl.swift` of the old app: these are the types to map. Use `@preconcurrency import HomeKit`, as #240 does.
  - Nothing uses the kinds until #257, so `main` is the same for users after this merges.

### #253. HomeKitClient: write a characteristic

- **Summary:** Add `HomeKitWriter`, which writes one characteristic and throws when HomeKit refuses, and a lint that keeps it in Comfort Zone.
- **Acceptance criteria:**
  - [ ] `HomeKitWriter`, `CharacteristicWrite` and `HomeKitWriteError` follow *HomeKitClient: kinds and writes*, and build for iOS, Mac Catalyst and the macOS host.
  - [ ] A write reaches the backend once, with its id and value. A write that fails throws `HomeKitWriteError` and is logged by id and code.
  - [ ] A write of an id that the backend does not know throws `unknownCharacteristic`.
  - [ ] After a write succeeds, each watcher of that characteristic gets the new value. Other watchers get nothing. A failed write gives nothing.
  - [ ] Behind `#if canImport(HomeKit)`, the live backend writes an `NSNumber` with `HMCharacteristic.writeValue(_:)`, and turns HomeKit's error into its code.
  - [ ] `lint-sandbox.sh` fails on `HomeKitWriter` or `homeKitWriter` outside the four paths of *HomeKitClient: kinds and writes*. `make lint` passes on `main`.
- **Test plan:** `HomeKitWriterTests`, with the in-memory backend: `aWriteReachesTheBackend()`, `aRefusedWriteThrowsItsCode()`, `anUnknownIDThrows()`, `aWriteReachesTheWatchers()`, `aWriteReachesOnlyItsWatchers()`, `aFailedWriteReachesNoWatcher()`, `aBooleanReachesWatchersAsOne()`, `aWriteStartsTheBackendOnce()`. `Scripts/tests/test_lints.py`: `homekit_writer_is_used_only_in_comfort_zone`, `comfort_zone_tests_may_use_the_writer`, `homekit_browser_may_not_use_the_writer`.
- **Notes:**
  - **Owned:** the lint is in `Scripts/`, so Brian approves the PR.
  - The in-memory backend reports each write on a stream, and fails the ids that a test names, so a test awaits the write and never polls.
  - #240 says that the backend calls only `readValue()` and `enableNotification(_:)` on a characteristic. After this ticket, `writeValue(_:)` is the one exception, and only through `HomeKitWriter`.
  - Log `HMError`'s code. Never log `localizedDescription`, which can name an accessory.
  - Nothing uses the writer until #261.

### #254. Comfort Zone skeleton

- **Summary:** Add the `comfortzone` applet: its tile, a root screen on Loading, and its root link.
- **Acceptance criteria:**
  - [ ] The tile "Comfort Zone" shows with `sofa.fill` in green, on iPhone, iPad and Mac, after the applets that exist.
  - [ ] `orchard://comfortzone` opens it. Any other path is not recognized.
  - [ ] The root shows Loading. Nothing asks HomeKit yet.
  - [ ] The applet's `README.md` and its row in `docs/applets.md` exist.
- **Test plan:** `ComfortZoneRouteTests`: `theRootRoundTrips()`, `rejectsAnotherPath()`. `ComfortZoneRootTests`: `opensOnLoading()`, `theRootLinkChangesNothing()`. `RegistryTests`: `comfortZoneIsRegistered()`.
- **Notes:**
  - Follow the `new-applet` skill and *The applet*. Add the targets to `Package.swift`, and the test target to `Orchard.xctestplan`. The applet depends on neither `HomeKitClient` nor SQLiteData yet.
  - Add the line at the end of `AppletRegistry.all`.
  - The README says: no data yet, no capabilities, a budget of 0, no background task, no sync yet, the root route, and that no link changes the home.
  - The row in `docs/applets.md`: `comfortzone`, Comfort Zone, [0003](specs/0003-comfort-zone.md), iPhone, iPad, Mac, 0, None, No.
  - A root link to the open applet changes nothing (assumption 13).

### #255. Comfort Zone: the presets and favorites tables

- **Summary:** Comfort Zone opens its own database, schema version 1, with `presets` and `favoriteZones`, and the queries that later tickets use. Nothing on screen changes.
- **Acceptance criteria:**
  - [ ] The migration `v1: create presets and favoriteZones` makes the tables of *Data*, and the schema test passes CloudKit's rules.
  - [ ] The database opens in `prepareDependencies(_:)` with Counter's checks, and sets `\.comfortZoneDatabaseStatus`. A damaged file, or one with an unknown migration, stays unchanged.
  - [ ] `Preset` stores `ClimateConfiguration`, `FanSpeed` and `LightsMode` as `StoredEnum`s. `Preset.content` follows *What a preset holds*.
  - [ ] Queries for presets: the listed presets, Recently Deleted, add, rename, soft delete and restore. A rename keeps a value that this build does not know.
  - [ ] Queries for favorites: whether a zone is a favorite, star, and remove the star, as *Favorites* says.
  - [ ] Nothing deletes a row.
  - [ ] `ShippedSchemas/ComfortZoneV1.swift` opens with its rows.
- **Test plan:** `ComfortZoneSchemaTests`: `followsCloudKitsRules()`, `everyMigrationMakesItsShippedSchema()`, `hasTheColumnsOfTheSpec()`, `aRowWithNoIDGetsALowerCaseUUID()`. `ComfortZoneMigrationTests`: `versionOneKeepsItsRows()`. `ComfortZoneOpeningTests`, as `CounterOpeningTests`: `aNewFileOpens()`, `aDamagedFileStaysUnchanged()`, `anUnknownMigrationStaysUnchanged()`. `PresetTests`: `aClimatePresetHasItsSettings()`, `aLightsPresetHasItsMode()`, `anUnknownModeNeedsANewerVersion()`, `anUnknownFanSpeedNeedsANewerVersion()`, `anEmptyFieldThatTheModeNeedsNeedsANewerVersion()`, `noModeNeedsANewerVersion()`, `bothModesNeedANewerVersion()`, `renameKeepsAnUnknownValue()`, `deleteSetsDeletedAt()`, `restoreClearsIt()`, `recentlyDeletedIsNewestFirst()`. `FavoriteZoneTests`: `aZoneIsAFavoriteWhenAnyRowIsLive()`, `starRestoresTheNewestRow()`, `starWithNoRowInsertsOne()`, `starTwiceAddsNoRow()`, `removingTheStarDeletesEveryRowSoftly()`, `twoRowsForOneZoneAreOneFavorite()`, `namesMatchExactly()`, `anotherHomeKeepsItsStars()`.
- **Notes:**
  - Copy the shape of Counter's `Persistence/` and of its schema, migration and opening tests. The migrations go in `ComfortZoneMigrations.swift`. Add the SQLiteData product to the target.
  - The enums go in `Persistence/` with their stored text: `allOff`, `fansOnly`, `cool`, `heatOil`, `heatElectric`, `heatBoth`; `auto`, `low`, `medium`, `high`; `off`, `on`, `dim`. Each has `unknown(String)`.
  - `ComfortZoneV1.swift` has a climate preset, a lights preset, a deleted preset, a preset with an unknown `climateMode` such as `boost`, two rows for one favorite zone with one of them deleted, and a favorite of another home. Use invented names only.
  - Version 1 has nothing to back up before it migrates.
  - Update the *Data kept* part of the README.

### #256. Comfort Zone: homes, access and the home menu

- **Summary:** The root follows HomeKit's homes. It shows Loading, No access or No homes, opens the last used home, and lets the user choose another home in the home menu.
- **Acceptance criteria:**
  - [ ] The root reads the homes only after it appears. So the Home question shows when a HomeKit applet first opens, and never at launch.
  - [ ] Each state of *Root* shows with its words. Open Settings calls `openAppSettings()`.
  - [ ] The chosen home follows *Root*, also after an update, and after the chosen home goes.
  - [ ] Choosing a home in the menu shows it and saves `selection.v1`. After a relaunch, it opens again.
  - [ ] Until #258, the dashboard state shows the chosen home's name and its number of zones, so that a choice has a visible effect.
  - [ ] The applet reaches HomeKit only through `\.homeKit`.
- **Test plan:** `ComfortZoneHomesTests`, with `TestStore` and a fake client: `nothingReadsTheHomesBeforeTheRootAppears()`, `staysLoadingUntilTheFirstUpdate()`, `aDenialShowsNoAccess()`, `restrictedAccessShowsNoAccess()`, `openSettingsAsksTheShell()`, `noHomesShowsNoHomes()`. `ComfortZoneChosenHomeTests`: `opensTheLastUsedHome()`, `opensThePrimaryHomeWithoutALastUsedHome()`, `aLastUsedHomeThatIsGoneOpensThePrimary()`, `opensTheFirstHomeWithNoPrimary()`, `choosingAHomeSavesIt()`, `anUpdateKeepsTheChosenHome()`, `aRemovedHomeChoosesAgain()`, `anUndecodableSelectionOpensThePrimary()`.
- **Notes:**
  - The rules are *Root* here, and *Root* and *The chosen home* in plan 0002. If HomeKit Browser's `Root/` has merged, copy it and change the words. Comfort Zone may not import it.
  - Add `HomeKitClient` to the target's dependencies. #238 allows it. The app then links HomeKit, which is why this waits for #241.
  - Test with a key-value store from `scope(to: "comfortzone")`, as Quotes' tests do. The `.task` effect has a cancel id.
  - Update the README: the states, the home menu, and `selection.v1` under *Data kept*.

### #257. Comfort Zone: zones and what their cards show

- **Summary:** Pure functions turn a home and its values into the zones of the dashboard: the cards of each zone, what each card shows, and the sections of each sheet. Nothing on screen changes.
- **Acceptance criteria:**
  - [ ] `DashboardZones.zones(in:)` follows *Zones*: rooms and accessories in HomeKit's order, display names, the cards in their order, and no zone without a card.
  - [ ] Each card's summary follows the table, with the old climate mode, target, subtitle and warning.
  - [ ] Each sheet's sections hold every accessory of the card's kind, in name order.
  - [ ] Each card lists the ids of the characteristics that it watches.
  - [ ] Temperatures follow the measurement system of `\.locale`.
- **Test plan:** `DashboardZonesTests`, with the invented home: `aZoneHasItsRoomsInOrder()`, `aZoneWithNoCardIsLeftOut()`, `cardsComeInTheirOrder()`, `aDisplayNameHasTheRoom()`, `eachCardWatchesItsCharacteristics()`. `ClimateSummaryTests`: `averagesTheCurrentTemperatures()`, `targetsWithinOneDegreeShowOneValue()`, `targetsFurtherApartShowARange()`, `aThermostatThatIsOffHasNoTarget()`, `heatingAndCoolingIsMixed()`, `heatingWithAFanIsHeatingAndFans()`, `aHeatTargetWithNothingRunningIsReadyToHeat()`, `nothingRunningIsIdle()`, `mixedWarnsTheZone()`, `aFanIsOnByItsCurrentState()`, `listsFiveAndCountsTheRest()`, `showsFahrenheitInTheUnitedStates()`, `showsCelsiusInFrance()`. `LightsSummaryTests`: `countsTheLightsThatAreOn()`, `aLightWithNoValueIsOff()`. `ValvesSummaryTests`: `countsTheOpenValves()`. `LocksSummaryTests`: `countsTheUnlockedLocks()`, `aJammedLockWarns()`, `anUnknownStateCountsAsUnlocked()`, `allLockedSaysSo()`. `SheetSectionsTests`: `climateSplitsActiveAndIdle()`, `everyLockIsInASection()`.
- **Notes:**
  - Read `DashboardCellProviders.swift`, `DashboardExpandedViews.swift` and `HomeKitExtensions.swift`.
  - Add `InventedHome.swift`, as *Test home* describes, with values that make each test's case.
  - Use the kinds of #252, never type strings.
  - Text that shows goes in the String Catalog, with plural forms where a count shows.

### #258. Comfort Zone: the dashboard

- **Summary:** Show the zones of the chosen home with their cards, collapsed or expanded, with live values and a Refresh button.
- **Acceptance criteria:**
  - [ ] The list follows *Dashboard*: name order, a zone's row, collapsed icons, expanded cards, and "Nothing to Show".
  - [ ] A card's values change when HomeKit reports a change, with no refresh. A row that leaves the screen stops its watch.
  - [ ] Refresh reads every characteristic of the zones on screen again, in every build.
  - [ ] The expanded zones stay after a relaunch, in `expandedZones.v1`.
  - [ ] Each card and icon has an accessibility label, and the list holds at the largest Dynamic Type size.
  - [ ] Every color and font comes from `DesignSystem`.
- **Test plan:** `DashboardTests`, with `TestStore` and a fake client: `zonesAreInNameOrder()`, `aRowThatAppearsWatchesItsZone()`, `aRowThatDisappearsStopsItsWatch()`, `aWatchedValueChangesTheCard()`, `anUpdateWithNewIDsRestartsTheWatch()`, `tappingAZoneExpandsIt()`, `expandingSavesTheZones()`, `theExpandedZonesOpenAgain()`, `anUndecodableValueStartsCollapsed()`, `refreshReadsEachValueOnScreen()`, `aFailedReadKeepsTheOldValue()`, `refreshIsOffWhileItRuns()`, `aHomeWithNoCardShowsNothingToShow()`.
- **Notes:**
  - Read `DashboardView.swift`, `DashboardZoneRow.swift`, `DashboardCard.swift` and `ExpandedStore.swift`.
  - `DashboardFeature` is in `Dashboard/`. Rows send `zoneAppeared` and `zoneDisappeared` as view actions.
  - Add to `DesignSystem` a color for each tint of the old Dashboard files, also those of the configurations and lights modes that #261 and #262 use, and text styles for the large values. Name each one for what it means.
  - The PR says what changes on screen. Update the README.

### #259. Comfort Zone: the sheet of each card

- **Summary:** A tap on a card shows every accessory of its kind in a sheet, with live values.
- **Acceptance criteria:**
  - [ ] Each sheet follows *Sheets*: the summary, the sections with their counts, every accessory, the title, and Done.
  - [ ] Values change while the sheet is open. Its watch stops when it closes.
  - [ ] A tap on a collapsed icon expands the zone and opens no sheet.
- **Test plan:** `CardSheetTests`, with `TestStore`: `tappingACardOpensItsSheet()`, `aCollapsedIconOpensNoSheet()`, `theSheetWatchesItsCard()`, `closingTheSheetStopsItsWatch()`, `aValueMovesALightBetweenSections()`, `doneClosesTheSheet()`.
- **Notes:**
  - Read `DashboardExpandedViews.swift`. The sections come from #257.
  - The dashboard's sheets are one `@Presents` destination enum.
  - The PR says what changes on screen. Update the README.

### #260. Comfort Zone: climate configurations and their writes

- **Summary:** Pure functions decide which accessories of a zone are radiators, heat pumps and fans, which configurations fit, their settings and defaults, and the writes of each configuration, room by room. Nothing on screen changes.
- **Acceptance criteria:**
  - [ ] The classifier follows *The classifier*, with the old rules for names, unchanged.
  - [ ] Each configuration fits as *Configurations* says, with its settings and the defaults of the old app.
  - [ ] The writes follow both tables of *The writes*, room by room, in the classifier's order.
  - [ ] Each row of the spec's climate table and each rule from real devices has a test, with the invented home.
- **Test plan:** `ClimateClassifierTests`, with the invented home: `aThermostatAndAFanOnOneAccessoryAreAHeatPump()`, `aThermostatAndAFanWithOneNameAreOneHeatPump()`, `namesThatShareFewerThanThreeCharactersStayApart()`, `theLongestSharedNameWins()`, `aThermostatAloneIsARadiator()`, `aFanAloneStaysAlone()`, `aSwitchWithTheHeatPumpsNameIsItsFanModeSwitch()`, `aSwitchNamedFanOnlyIsTheFanModeSwitch()`, `aRadiatorTakesNoSwitch()`. `ClimateConfigurationTests`: `allOffFitsAnyClimateAccessory()`, `fansOnlyNeedsAFan()`, `coolAndHeatElectricNeedAHeatPump()`, `heatOilNeedsARadiator()`, `heatBothNeedsBoth()`, `fansOnlyOffersNoAuto()`, `oscillationNeedsASwingMode()`, `theSheetOpensOnFansOnly()`, `theSheetOpensOnTheFirstThatFits()`, `coolStartsAt72InFahrenheit()`, `coolStartsAt22InCelsius()`, `theFanStartsOnAutoWhereItIsOffered()`, `theFanStartsLowWithoutAuto()`, `oscillationStartsOnWhereTheZoneHasIt()`, `aStepIsOneDegreeInTheDevicesUnit()`. `ClimatePlanTests`, one for each row of the table: `allOffTurnsEveryAccessoryOff()`, `fansOnlyRunsTheFansAndStopsTheRadiators()`, `coolCoolsHeatPumpsAndLeavesFansAlone()`, `heatOilHeatsRadiatorsAndStopsHeatPumps()`, `heatElectricHeatsHeatPumpsAndStopsRadiators()`, `heatBothGivesEachItsOwnTarget()`. One for each rule: `turningAThermostatOffWritesOnlyItsMode()`, `fansOnlyWithASwitchLeavesTheThermostatAlone()`, `fansOnlyWithoutASwitchStopsTheThermostatThenRunsTheFan()`, `allOffNeverWritesTheFanModeSwitch()`, `aFanGetsItsModeBeforeItsPowerAndSpeed()`, `autoWritesNoSpeed()`, `aMissingCharacteristicIsSkipped()`, `writesAreGroupedByRoomInOrder()`.
- **Notes:**
  - Read `ClimateControl.swift`, and `applyDefaults(for:)` and `TemperatureStepper` in `ClimateControlSheet.swift`. Copy the logic, and change only the types.
  - The device's unit comes from `\.locale`. Fix the locale in each test.
  - This is `risk:high` although it stores nothing: a wrong write can start a heat pump again.

### #261. Comfort Zone: apply to a zone, and the lights sheet

- **Summary:** Add the runner that applies writes to a zone, the alert that names the accessories that failed, and the lights sheet: Off, On or Dim for every light of a zone.
- **Acceptance criteria:**
  - [ ] The runner follows *Applying*: rooms at the same time, a room's writes in order, and the next write after one fails.
  - [ ] The root runs each apply, and nothing cancels it: not closing the sheet, not another home, not an update.
  - [ ] When an accessory fails, the alert names it. With no failure, nothing shows.
  - [ ] The lights sheet follows *Lights*. Configure in the lights card's sheet opens it. Apply closes both sheets.
  - [ ] While a zone applies, Apply is off for it.
- **Test plan:** `ZoneWriteRunnerTests`, with a fake `HomeKitWriter` that reports each write on a stream and holds it until the test lets it go: `writesInOneRoomRunInOrder()`, `roomsRunAtTheSameTime()`, `aFailedWriteDoesNotStopTheRoom()`, `failuresNameEachAccessoryOnce()`, `noFailureNamesNothing()`. `LightsPlanTests`: `offTurnsEachLightOff()`, `onSetsFullBrightness()`, `dimSetsTheBrightness()`, `dimTurnsOnALightThatCannotDim()`, `aZoneWithNoLightHasNoWrites()`. `LightsSheetTests`, with `TestStore`: `opensOnOnAtHalf()`, `theSliderShowsOnlyForDimWithADimmableLight()`, `applyHandsTheWritesToTheRoot()`, `noLightTurnsApplyOff()`. `ApplyTests`: `aFailureShowsTheAlert()`, `noFailureShowsNothing()`, `closingTheSheetKeepsTheApply()`, `choosingAnotherHomeKeepsTheApply()`, `aZoneThatAppliesTurnsApplyOff()`.
- **Notes:**
  - Read `LightsControl.swift`, `LightsControlSheet.swift`, and `apply` in `ClimateControl.swift`.
  - The runner is in `Applying/` and knows nothing about climate or lights.
  - The apply's cancel id is the zone's id, and no action cancels it. `closingTheSheetKeepsTheApply()` closes the sheet while the fake writer holds a write, then lets it go.
  - Save as Preset in the lights sheet comes in #263.
  - The PR says what changes on screen. Update the README.

### #262. Comfort Zone: the climate sheet

- **Summary:** Configure in the climate card's sheet opens the climate sheet: choose a configuration and its settings, see which accessories change, and apply.
- **Acceptance criteria:**
  - [ ] The sheet follows *The sheet*: the text, the grid with the configurations that do not fit turned off, the settings that apply, the defaults, and Applies to.
  - [ ] Temperatures show and step in the device's unit.
  - [ ] Apply hands the writes of #260 to the root and closes both sheets. Cancel writes nothing.
- **Test plan:** `ClimateSheetTests`, with `TestStore` and the invented home: `opensOnFansOnly()`, `aConfigurationThatDoesNotFitCannotBeChosen()`, `choosingCoolSetsItsDefaults()`, `heatBothShowsTwoTargets()`, `oscillationShowsOnlyWhereTheZoneHasIt()`, `aStepMovesOneDegree()`, `appliesToListsOnlyTheAccessoriesThatChange()`, `applyHandsThePlanToTheRoot()`, `cancelWritesNothing()`.
- **Notes:**
  - Read `ClimateControlSheet.swift`.
  - The PR says what changes on screen. Update the README.

### #263. Comfort Zone: save and apply presets

- **Summary:** Save as Preset in the climate and lights sheets keeps the settings under a name. A zone's presets menu lists the presets that fit it, and a tap applies one.
- **Acceptance criteria:**
  - [ ] Save as Preset follows *Presets*: the alert, the trimmed name, the fields kept, and "Saved" for 2 seconds.
  - [ ] The presets menu lists the presets that fit the zone, in name order, and "No presets fit <zone>" when none does.
  - [ ] A tap applies the preset through the root, with the failure alert.
  - [ ] A preset that needs a newer version fits no zone.
  - [ ] When the database did not open, the menu and Save as Preset are not there.
- **Test plan:** `SavePresetTests`, with `TestStore` and an in-memory database: `saveKeepsTheClimateSettings()`, `saveKeepsOnlyTheFieldsTheConfigurationUses()`, `saveKeepsTheLightsMode()`, `aNameOfSpacesCannotBeSaved()`, `theNameIsTrimmed()`, `savedShowsForTwoSeconds()`. `PresetsMenuTests`: `listsThePresetsThatFit()`, `aClimatePresetFitsWhenItsConfigurationFits()`, `aLightsPresetNeedsALight()`, `aPresetThatNeedsANewerVersionFitsNoZone()`, `noPresetSaysSo()`, `tappingAPresetAppliesIt()`, `noDatabaseHidesPresets()`.
- **Notes:**
  - Read `SavePresetButton.swift`, `ConfigurationApplier.swift` and the menu in `DashboardZoneRow.swift`.
  - The menu follows the database with `@FetchAll`.
  - "Manage Presets…" comes in #264.
  - The PR says what changes on screen. Update the README.

### #264. Comfort Zone: Manage Presets and Recently Deleted

- **Summary:** Manage Presets lists every preset, with Rename and Delete. Recently Deleted restores a deleted preset. `orchard://comfortzone/presets` opens Manage Presets.
- **Acceptance criteria:**
  - [ ] "Manage Presets…" in each presets menu opens it, and it opens in every state of the root.
  - [ ] The list, the summaries, "Needs a newer version", Rename, Delete and the empty state follow *Presets*.
  - [ ] Recently Deleted lists the deleted presets, the newest deletion first, and Restore puts one back.
  - [ ] `orchard://comfortzone/presets` opens Manage Presets. No link writes to the home.
  - [ ] When the database did not open, Manage Presets shows "Your presets are safe".
- **Test plan:** `ManagePresetsTests`: `listsPresetsInNameOrder()`, `aPresetShowsItsSummary()`, `aPresetFromANewerBuildSaysSo()`, `renameKeepsTheSettings()`, `deleteMovesItToRecentlyDeleted()`, `restorePutsItBack()`, `recentlyDeletedIsNewestFirst()`, `noPresetShowsTheEmptyState()`, `noDatabaseSaysTheDataIsSafe()`. `ComfortZoneRouteTests`: `presetsRoundTrips()`, `rejectsAnUnknownPath()`. `ComfortZoneLinkTests`: `thePresetsLinkOpensManagePresets()`, `thePresetsLinkWorksWithNoAccess()`, `noLinkWritesToTheHome()`.
- **Notes:**
  - Read `ConfigurationsManageSheet.swift`, and Counter's `RecentlyDeleted/`.
  - `noLinkWritesToTheHome()` opens each route with `\.homeKitWriter` left unimplemented, so a write fails the test.
  - The PR says what changes on screen. Update the README's routes.

### #265. Comfort Zone: favorite zones

- **Summary:** The star of a zone makes it a favorite, and favorites come first.
- **Acceptance criteria:**
  - [ ] The star follows *Favorites*, through the queries of #255.
  - [ ] Favorites come first, then the other zones, each in name order.
  - [ ] When the database did not open, no star shows, and the zones are in name order.
- **Test plan:** `FavoriteZonesTests`, with `TestStore` and an in-memory database: `aStarMakesAZoneComeFirst()`, `removingTheStarPutsItBack()`, `aRowThatArrivesLaterStarsTheZone()`, `twoRowsAreOneStar()`, `aRenamedZoneLosesItsStar()`, `noDatabaseShowsNoStar()`.
- **Notes:**
  - Read `FavoritesStore.swift`, and the star in `DashboardZoneRow.swift`.
  - The list follows the database with `@FetchAll`, so a row that sync adds later shows at once.
  - The PR says what changes on screen. Update the README.

### #266. Comfort Zone: daily backups

- **Summary:** Comfort Zone writes one backup of its database a day when it opens, and keeps the newest 7, as Counter does.
- **Acceptance criteria:**
  - [ ] The first open of a day writes `Backups/automatic/<day>.sqlite`, after the migrations. A second open on that day writes nothing.
  - [ ] With 7 backups, a new one replaces the oldest. When neither table has a row, deleted rows included, the backup is `-empty` and never replaces a backup with rows.
  - [ ] A failed copy leaves the older backups as they were, and Comfort Zone still opens.
- **Test plan:** `ComfortZoneBackupTests`, with a fixed date, calendar and time zone: `theFirstOpenOfADayWritesABackup()`, `aSecondOpenThatDayWritesNone()`, `theEighthDayReplacesTheOldest()`, `noRowsNeverReplacesABackupWithRows()`, `aFavoriteAloneCountsAsRows()`, `deletedPresetsCountAsRows()`, `aBackupHasTheSameRows()`, `aFailedCopyKeepsTheOlderBackups()`, `aDatabaseThatDidNotOpenGetsNoBackup()`.
- **Notes:** Copy Counter's `CounterBackups.swift` from #215 into `Persistence/ComfortZoneBackups.swift`, with the rules in plan 0001's *Backups*. Update the *Data kept* part of the README.

### #267. Comfort Zone: sync presets and favorites

- **Summary:** Comfort Zone syncs `presets` and `favoriteZones` with `iCloud.net.brianpartridge.orchard.comfortzone`, as Counter syncs its counters. Its delegate keeps every row after an account change, and it reports its sync status.
- **Acceptance criteria:**
  - [ ] The manifest and the entitlements follow *Sync*. The real registry and the real entitlements pass plan 0001's checks.
  - [ ] The engine starts when Comfort Zone opens, after the migrations and the daily backup, only when the database opened and the build has CloudKit. Only the two tables sync.
  - [ ] Starting sync on a database with rows leaves every row as it was.
  - [ ] A preset from another device fits and applies here. A favorite from another device comes first here.
  - [ ] After a sign out or a change of account, the delegate writes `Backups/account-change/when-asked.sqlite`, keeps every row, and saves the question. When that backup fails, the question is still saved, and no row goes.
  - [ ] Comfort Zone reports its status as plan 0001's *Status rules* say, and `scopeWillEnd()` stops the engine and the work that watches it.
  - [ ] With no iCloud account, or with no network, each screen works as before.
  - [ ] The PR has a *CloudKit schema* section, and stays in draft until Brian says that the deploy is done.
- **Test plan:** `ComfortZoneSyncTests`, in SQLiteData's test context, with no network: `onlyPresetsAndFavoritesSync()`, `startingSyncKeepsEveryRow()` from `ComfortZoneV1`, `noEngineWithoutCloudKit()`, `noEngineWhenTheDatabaseDidNotOpen()`, `aFailedStartIsKept()`, `aSignOutKeepsEveryRow()`, `aSwitchOfAccountKeepsEveryRow()`, `anAccountChangeBacksUpAndSavesTheQuestion()`, `aFailedBackupStillDeletesNothing()`, `aSignInAsksNothing()`, `scopeWillEndStopsTheEngine()`. `ComfortZoneSyncStatusTests`, with `TestStore` and a fake client: `aSyncOnAppearReportsUpToDate()`, `aNetworkErrorReportsWaitingForICloud()`, `aFullICloudReportsTheProblem()`, `syncingIsReportedWhileTheEngineWorks()`, `aFailedStartReportsCouldNotStart()`, `anUnavailableDatabaseReportsIt()`. `PresetsMenuTests`: `aPresetFromAnotherDeviceApplies()`. `FavoriteZonesTests`: `aFavoriteFromAnotherDeviceComesFirst()`.
- **Notes:**
  - Copy Counter's `Sync/` from #216 into `Sync/`, with `\.comfortZoneSync`. Follow plan 0001's *How an applet syncs*.
  - A test of a row "from another device" inserts a row with a new id, as the engine would.
  - Add the container to `App/Orchard.entitlements`. Xcode Cloud signs with it, so Brian creates the container first (*Brian's prerequisites*).
  - The *CloudKit schema* section lists the record types `presets` and `favoriteZones` with their fields. Then follow the `release` skill: ask "Is this schema final, and is it in Production now?", and add `needs:brian`.
  - Update the README (the iCloud sync row, what syncs, the newest edit of each field, the backups) and the row in `docs/applets.md`.

### #268. Comfort Zone: ask after an iCloud account change

- **Summary:** After a change of the iCloud account, Comfort Zone asks once whether to keep its presets and favorite zones on this device or remove them, as Counter does.
- **Acceptance criteria:**
  - [ ] The alerts, the default, the second confirmation and the second backup work as in #217.
  - [ ] Remove writes `Backups/account-change/before-removal.sqlite`, then removes only the presets and favorites of this device. The key-value settings stay.
  - [ ] When the backup fails, nothing is removed, Comfort Zone says so, and the question stays open.
  - [ ] The question shows in every state of the root, also with no access.
- **Test plan:** `ComfortZoneAccountQuestionTests`, with `TestStore` and a fake client: `anOpenQuestionShowsOnAppear()`, `keepClosesTheQuestionAndChangesNothing()`, `removeAsksAgain()`, `cancelInTheSecondAlertKeeps()`, `removeBacksUpThenRemoves()`, `aFailedBackupRemovesNothing()`, `aQuestionWhileOpenShowsAtOnce()`, `aClosedQuestionDoesNotShowAgain()`, `theQuestionShowsWithNoAccess()`. `ComfortZoneSyncTests`: `removalWritesTheSecondBackupFirst()`.
- **Notes:**
  - Copy #217 into Comfort Zone's root.
  - The words: "You signed out of iCloud", or "The iCloud account changed". "Your presets and favorite zones are still on this device. The copy in iCloud does not change." The second alert: "Remove all presets and favorite zones from this device?", with "Comfort Zone keeps a backup in its data, which you can export in Settings, Data.", and Remove and Cancel. A failure: "Could not remove the presets", with "Nothing was removed. Your presets and favorite zones are still on this device."
  - The PR says what changes on screen.

### #269. Agent rules: Comfort Zone writes to HomeKit and syncs

- **Summary:** Add the decisions of this plan to the rules that workers read: only Comfort Zone writes to HomeKit, through `HomeKitWriter`, and Comfort Zone syncs `presets` and `favoriteZones`.
- **Acceptance criteria:**
  - [ ] Non-negotiable 2 in `AGENTS.md` says that only `ComfortZoneApplet` uses `HomeKitWriter`.
  - [ ] The `orchard-architecture` skill says the same, in its row for `HomeKitClient`.
  - [ ] The `applet-persistence` skill names Comfort Zone's synced tables, with a link to spec 0003, beside Counter and Quotes.
  - [ ] `.github/copilot-instructions.md` names a use of `HomeKitWriter` outside Comfort Zone as a sandbox break.
- **Test plan:** Brian reads the diff. `make lint` passes.
- **Notes:** **Brian starts this in a normal session,** because workers may not edit `AGENTS.md` or `.claude/`. Assign it to him. Take the words from *HomeKitClient: kinds and writes* and *Sync*. It waits for #223 and #238, which change the same files.

## Coverage

| Spec | Requirement | Where |
| --- | --- | --- |
| Scope | A dashboard of the zones of a home, with climate, lights, valves and locks | #257, #258 |
| Scope | Set the climate or the lights of a whole zone | #260, #261, #262 |
| Scope | Save settings as a preset, and apply it to any zone that it fits | #263 |
| Scope | Favorite zones come first | #265 |
| Scope | Presets and favorites sync | #267 |
| What must exist first | Spec 0001: entitlements, `.cloudSync`, account and backup rules | Plan 0001; #266, #267, #268 |
| What must exist first | Spec 0002: `HomeKitClient`, the HomeKit entitlement, the source code rules | Plan 0002; #252, #253, #256, *The source code* |
| Design source | The old Dashboard screens; Ready with no Design stage; `DesignSystem` colors, type and spacing | Every screen ticket; #258 |
| Dashboard | Favorites first, then by name; no zone with nothing to show | #257, #258, #265 |
| Dashboard | A zone's name, presets menu, star, and a card for each kind | #258, #263, #265 |
| Dashboard | Small icons when collapsed, full cards when expanded | #258 |
| Dashboard | What each card shows; the warnings for heat and cool at once, and for a jammed lock | #257, #258 |
| Dashboard | A tap on a card opens a sheet with every accessory; Configure for climate and lights | #259, #261, #262 |
| Dashboard | The home menu; Refresh reads every value on screen | #256, #258 |
| Climate | Pick a configuration and its settings, see what changes, apply | #262 |
| Climate | The table of configurations | #260 |
| Climate | A configuration that does not fit is off | #260, #262 |
| Climate | Settings only where they apply; the unit of the device | #260, #262 |
| Climate | The defaults of the old app | #260 |
| Climate | The rules from real devices | #260, #261 |
| Lights | Off, On, Dim from 1 to 100 percent; On sets full brightness; Dim turns on a light that cannot dim | #261 |
| Presets | Save as Preset asks for a name | #263 |
| Presets | The presets menu lists the presets that fit; a tap applies | #263 |
| Presets | Manage Presets with Rename and Delete; Recently Deleted restores | #264 |
| Failures | The other accessories still change; a message names those that failed | #261 |
| Failures | Loading, no permission and no homes, as in spec 0002 | #256 |
| Data | `presets` | #255 |
| Data | `favoriteZones`, by name | #255, #265 |
| Data | `selection.v1` and `expandedZones.v1` stay on the device | #256, #258 |
| Data | Soft deletes; Recently Deleted; a star clears `deletedAt` | #255, #264, #265 |
| Data | Two devices add the same favorite | #255, #265, #267 |
| Data | An unknown value stays; "Needs a newer version" | #255, #263, #264 |
| Data | Every preset and favorite survives an update | #255 (shipped schema), #266 |
| Data | Names only in the private iCloud database, never in logs | *Names stay private*, #253, #267 |
| Data | CloudKit's rules | #255 |
| Data | The container, created by Brian; the schema in Production first | #267, *Brian's prerequisites* |
| Deep links | `orchard://comfortzone` | #254, #256 |
| Deep links | `orchard://comfortzone/presets` | #264 |
| Deep links | No link changes an accessory | #253, #264 |
| Notifications | None | Nothing to build |
| Assumptions | The Refresh button in every build | #258 |
| Assumptions | The failure message, Recently Deleted and "Needs a newer version" | #261, #264, #255 |

| Acceptance criterion of the spec | Tests | Device check |
| --- | --- | --- |
| The dashboard shows each zone with its climate, lights, valves and locks, and the values change without a refresh | `cardsComeInTheirOrder()`, `aWatchedValueChangesTheCard()`, `aWriteReachesTheWatchers()` | yes |
| I can set the climate of a whole zone in one step, and each accessory gets the state in the climate table | The six row tests of `ClimatePlanTests`, `applyHandsThePlanToTheRoot()` | yes |
| After All Off, no heat pump starts again by itself | `turningAThermostatOffWritesOnlyItsMode()`, `allOffNeverWritesTheFanModeSwitch()` | yes |
| I can set all the lights of a zone to off, on or a brightness | `offTurnsEachLightOff()`, `onSetsFullBrightness()`, `dimSetsTheBrightness()` | yes |
| A preset saved on my iPhone is on my Mac after a sync, and applies there | `onlyPresetsAndFavoritesSync()`, `aPresetFromAnotherDeviceApplies()` | yes |
| A favorite zone comes first on each device | `aStarMakesAZoneComeFirst()`, `aFavoriteFromAnotherDeviceComesFirst()` | yes |
| A deleted preset comes back from Recently Deleted | `deleteMovesItToRecentlyDeleted()`, `restorePutsItBack()` | yes |
| When an accessory does not answer, a message names it, and the others still change | `aFailedWriteDoesNotStopTheRoom()`, `failuresNameEachAccessoryOnce()`, `aFailureShowsTheAlert()` | yes |
| No link changes my home | `noLinkWritesToTheHome()`, `homekit_writer_is_used_only_in_comfort_zone` | yes |
| The host tests cover each row of the climate table and each rule from real devices, with an invented home | `ClimatePlanTests` and `ClimateClassifierTests` (#260), `ZoneWriteRunnerTests` (#261), with `InventedHome.swift` | no |

## Filing

- Create one epic, "Comfort Zone", with links to the spec and this plan, and 18 sub-issues in the order of the table.
- Every ticket starts in Ready. The spec has no Design stage. pear waits for the blockers itself.
- The blockers in plans 0001 and 0002 are their issue numbers.
- Assign #269 to Brian. pear skips a ticket with an assignee.
- Use `--body-file` for every body.

## Risks

- **A write can start a heat pump again.** Each rule from real devices is a test (#260, #261). #260 and #261 are `risk:high`, so their reviewer runs on Fable. Brian checks All Off on devices.
- **HomeKit runs only on a device.** The kinds and the live write (#252, #253) are thin, and the rest runs on the host with the in-memory backend and the invented home.
- **HomeKit Browser could start to write.** The lint of #253 keeps `HomeKitWriter` in Comfort Zone, and #269 writes the rule down.
- **A write that HomeKit never answers** keeps a zone applying until HomeKit gives up. This plan adds no time limit (*Later*).
- **Closing the applet during an apply** stops the writes that have not started, so some accessories of the zone have changed and others have not. Applying again sets the zone.
- **Targets are written as the old app writes them.** A step in °F makes a value such as 22.22 °C. A thermostat with a step of 0.5 may round it. The old app works so on Brian's devices.
- **The default delegate deletes every local row** on a sign out. #267 implements the account change method, and a test signs out and counts the rows.
- **A deleted iCloud zone deletes the local rows for real.** The daily backups of #266 keep 7 days, and an empty backup never replaces one with rows. Brian never resets Development while a device with real data uses it.
- **A hard delete in a synced table deletes the row on every device.** The lint bans `DELETE FROM`. Only `deleteLocalData()` removes rows, after two confirmations and a backup (#268), and it sends no deletes.
- **The schema in Production is permanent.** Version 1 has every column that the spec names, and #267 stays in draft until Brian deploys.
- **A newer build's values.** The `StoredEnum`s keep text that this build does not know, `Preset.content` says "Needs a newer version", and a rename changes only the name.
- **Names in a public repo.** Tests use an invented home, and logs have no names.
- **Copies of code.** HomeKit Browser's root rules have a second copy, and Counter's sync a third. A fix in one must go to the others. The reviewers of #256 and #266 to #268 compare them with the originals.
- **The top left corner.** On an iPhone, the home menu is where the shell's Close button is. #197 decides the fix for every applet.
- **Large homes.** Only the zones on screen and an open sheet are watched, and the hub shares the notifications.
- **This plan builds on two open plans.** If #204 or #207 changes, this plan changes before its tickets are filed.

## Later

- **Shortcuts, Siri and App Intents,** a non-goal of the spec, for a later spec.
- **A shared module for the sync parts.** Comfort Zone makes the third copy. It needs Brian's decision, because decision 7 of plan 0000 keeps them in each applet.
- **The chosen-home rule in `HomeKitClient`,** so that both HomeKit applets share one copy.
- **Targets limited to a thermostat's range,** from its metadata. The old app has no limit.
- **A time limit for a write** that HomeKit never answers.
- **Configure on an expanded card,** as the old app has it.
- **A star that survives a renamed home or zone.**
- **Presets that hold climate and lights together,** which the old model allowed but no screen made.
- Non-goals of the spec: control of valves and locks, changes to zones, rooms or accessories, schedules and automations, and an import from the old app.
