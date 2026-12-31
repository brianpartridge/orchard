# Plan 0002: HomeKit Browser

- **Spec:** `docs/specs/0002-homekit-browser.md`
- **Design needed:** no. The applet is new and the spec's visual score is 4, but Brian decided on 2026-12-27 that the current screens of the old app are the design. Each screen ticket names the old files that are its design, and starts in Ready. Its PR says what changes on screen (`ui:small`).
- **New dependencies:** None. HomeKit is a system framework. `HomeKitClient` uses swift-dependencies, which `Package.resolved` already has.
- **CloudKit container:** None. The applet does not sync.

This plan has 12 tickets. #238 to #242 are shared with Comfort Zone (spec 0003): the module rules, `HomeKitClient`, the app target, and a way for an applet to open Orchard's settings. #243 to #249 are the applet.

## Approach

### Shape

Three layers:

1. **`HomeKitClient`**, a new foundation module. It turns HomeKit's classes into `Sendable` values, gives the homes as a stream, and reads and watches values. One hub for the process owns the one home manager and counts the watchers of each characteristic. The hub's logic runs on the host with an in-memory backend. Only the thin backend that talks to HomeKit is behind `#if canImport(HomeKit)`. The planner checked the Xcode 27.2 SDK: the macOS SDK has HomeKit only under `System/iOSSupport`, for Mac Catalyst, so `canImport(HomeKit)` is false in the host tests.
2. **The app target** declares HomeKit: the entitlement, the permission text and the Mac sandbox key. A build flag keeps the local Mac build, which has no profile, away from HomeKit.
3. **The applet `homekitbrowser`.** Its root follows the homes and shows the states. Its browser has one tree model for the live home and for an open snapshot, because a snapshot becomes the same value types as a live home. So the tree, the search and the details are written once, as pure functions with tests.

The applet never writes to HomeKit. In this plan `HomeKitClient` has no call that writes, and only `HomeKitClient` may import HomeKit (#238). Comfort Zone adds the write call with its first use, as the spec says.

### The source code

The old app is in `brianpartridge/homekitbrowser`, at commit `65dbe8ea648a0a7f63e49b54e9f46a67143b55b1`. `pear-robot` can read it. Read a file with:

```
gh api -H "Accept: application/vnd.github.raw" "repos/brianpartridge/homekitbrowser/contents/<path>?ref=65dbe8ea648a0a7f63e49b54e9f46a67143b55b1"
```

| Old file in `HomeKitBrowser/` | What it holds | Goes to |
| --- | --- | --- |
| `HomeKitStore.swift`, `SubscriptionManager.swift`, `HomeKitExtensions.swift` | The home manager, its delegates, the cache of values, the counted subscriptions | `HomeKitClient` (#239, #240) |
| `HKNode.swift`, `SnapshotNode.swift`, `TreeNode.swift` | The tree, its order, the details of each kind, the search | `Browser/` and `Details/` (#245 to #247) |
| `ContentView.swift`, `HomePickerMenu.swift` | The first home, the home menu | `Root/` (#244) |
| `BrowserView.swift`, `TreeBrowserView.swift`, `NodeRow.swift`, `NodeDetailView.swift` | The split view, the rows, the details, the Snapshot menu and the banner | #244 to #249 |
| `HomeKitSnapshot.swift`, `HomeKitSnapshotCapture.swift`, `HomeKitSnapshotDocument.swift` | The snapshot format, the capture, the file name | `Snapshots/` (#248, #249) |
| `HomeKitBrowser.entitlements`, and `HomeKitBrowser.xcodeproj/project.pbxproj` at the top of the repo | The keys that HomeKit needs | `App/` (#241) |

The Dashboard files belong to Comfort Zone: `Dashboard*`, `ClimateControl*`, `Configuration*`, `Lights*`, `FavoritesStore.swift`, `ExpandedStore.swift`, `SavePresetButton.swift` and `SavedConfiguration.swift`. `AppState.swift` and `HomeKitBrowserApp.swift` switch between the old app's two tabs, which Orchard does not need.

What changes in the copy:

- The `@Observable` store and its delegates become the hub and backend of `HomeKitClient`, and TCA reducers in the applet.
- `waitUntilLoaded(timeout:)` polls with `Task.sleep`. The client's stream gives its first value when HomeKit answers, so nothing waits or polls.
- `@AppStorage` and `UserDefaults.standard` become `selection.v1` in the applet's `\.keyValueStore`.
- `Date()`, `DateFormatter` and `Bundle.main` become dependencies.
- No `#Preview`, `print` or `DispatchQueue`.
- `Dictionary(uniqueKeysWithValues:)` in `SnapshotNode.swift` crashes on a file with two rooms of one name. Orchard does not crash on any file.
- The old app logs names with `privacy: .public`. Orchard logs no names (see *Names stay private*).

### HomeKitClient (#239, #240)

`OrchardKit/Sources/HomeKitClient` is a library target with its product, and its test target is `HomeKitClientTests`. It depends only on Dependencies and DependenciesMacros, and on HomeKit behind `#if canImport(HomeKit)`. It does not depend on `Platform`. It logs to its own category, `_homekit`, a name that no applet id can have, as the shell uses `_shell`.

**Value types.** Each one is `Equatable` and `Sendable`. No HomeKit class leaves the module. Lists keep HomeKit's order; the applet sorts what it shows.

| Type | Fields |
| --- | --- |
| `Home` | `id: UUID`, `name`, `isPrimary`, `currentUserName: String?`, `rooms: [Room]`, `zones: [Zone]`, `accessories: [Accessory]` (every accessory of the home) |
| `Room` | `id`, `name`, `accessoryIDs: [UUID]` |
| `Zone` | `id`, `name`, `roomIDs: [UUID]` |
| `Accessory` | `id`, `name`, `manufacturer`, `model`, `firmwareVersion` (each `String?`), `category: String` (HomeKit's localized description), `isReachable`, `isBridged`, `isBlocked`, `roomID: UUID?`, `services: [Service]` |
| `Service` | `id`, `name`, `serviceType: String`, `isPrimary`, `isUserInteractive`, `characteristics: [Characteristic]` |
| `Characteristic` | `id`, `localizedDescription`, `characteristicType: String`, `metadata: CharacteristicMetadata`, `properties: CharacteristicProperties`, `value: CharacteristicValue?` (HomeKit's value when it last gave the home) |
| `CharacteristicMetadata` | `format`, `units`, `manufacturerDescription` (each `String?`), `minimumValue`, `maximumValue`, `stepValue` (each `Double?`), `maxLength: Int?` |
| `CharacteristicProperties` | `isReadable`, `isWritable`, `supportsEventNotification`, `isHidden` |
| `CharacteristicValue` | `text: String`, `number: Double?` for a number or a Boolean, `string: String?` for text. `init(homeKitValue: Any)` sets `text` to `String(describing:)` of HomeKit's value, as the old app shows and exports it. It runs on the host. `init(text:)` is for a value from a snapshot. |
| `HomeKitAccess` | `authorized`, `denied` or `restricted` |
| `HomesUpdate` | `access`, `homes: [Home]` |
| `CharacteristicUpdate` | `id`, `value` |

**The client.** `HomeKitClient` is a `@DependencyClient` behind `\.homeKit`. Its test value fails a test that uses it without an override.

| Call | Contract |
| --- | --- |
| `homes() -> AsyncStream<HomesUpdate>` | The first value comes when HomeKit first answers: it gave the homes, or it said that Orchard has no access. Then a new value comes for each change that HomeKit reports. A second caller gets the newest value at once. |
| `readValue(_ id: UUID) async throws -> CharacteristicValue?` | Reads one value from the accessory |
| `watch(_ ids: Set<UUID>) -> AsyncStream<CharacteristicUpdate>` | Reads each value first, then gives each change, until the caller stops reading |

**The hub.** `HomeKitHub` is an actor over `HomeKitBackend`, a struct of closures: `start() -> AsyncStream<HomeKitEvent>` (each event is `.homes(HomesUpdate)` or `.value(CharacteristicUpdate)`), `read(_:)` and `setNotifications(_:on:)`.

- The live client uses one hub for the process, a `static let`. Making it starts nothing. The first call of `homes()` or `watch(_:)` starts the backend, once. So the first HomeKit applet that opens creates the home manager, and a launch of Orchard never does.
- It counts the watchers of each characteristic. The first watcher turns HomeKit's notification on, and the last one to stop turns it off. Two watchers share one notification.
- A read or a notification change that fails is logged by id, and the watch goes on, as in the old app.
- In #239, the live client uses `HomeKitBackend.unavailable`, which gives `HomesUpdate(access: .restricted, homes: [])`. #240 adds the real backend.
- Tests use an in-memory backend that reports each call on a stream, so a test awaits the call and never polls.

**The live backend (#240)** is behind `#if canImport(HomeKit)`. It is a `@MainActor` class that owns the `HMHomeManager` and is its delegate, and the delegate of each home and each accessory. It copies the callbacks of `HomeKitStore.swift`: each change of structure, of a name or of reachability reads the whole graph again and sends `.homes`. A value change sends `.value`. On a characteristic it calls only `readValue()` and `enableNotification(_:)`, never a call that changes the home.

| HomeKit's status | What the backend sends |
| --- | --- |
| No `.determined` | Nothing, so the applet stays on Loading while the system asks |
| `.restricted` | `restricted` |
| `.determined` without `.authorized` | `denied` |
| `.authorized` | `authorized` with the homes, after `homeManagerDidUpdateHomes` |

It creates the home manager only when `Info.plist` has `OrchardHomeKit` = `YES` (#241). Without it, and on the macOS host, the live client is `unavailable`. So until #241 merges, and in the local Mac build, no code creates a home manager.

### The app target (#241)

| File | Change |
| --- | --- |
| `App/Orchard.entitlements` | `com.apple.developer.homekit` true, and `com.apple.security.personal-information.home` true, the Mac sandbox key for Home data. The old app has both. |
| `App/Info.plist` | `NSHomeKitUsageDescription` = "Orchard shows and controls the accessories in your home.", and `OrchardHomeKit` = `$(ORCHARD_HOMEKIT)` |
| `App/Config/Shared.xcconfig` | `ORCHARD_HOMEKIT = YES` |
| `Makefile` | `MAC_SETTINGS` adds `ORCHARD_HOMEKIT=NO` and `CODE_SIGN_ENTITLEMENTS=App/OrchardLocal.entitlements` |
| `App/OrchardLocal.entitlements` | The App Sandbox and user-selected files only |

`make build-mac` signs the app ad hoc. macOS does not start an app that has a restricted entitlement, such as HomeKit, without a profile. So the local build gets its own entitlements, and the flag keeps the live backend from making a home manager there. Plan 0001 (#204, still open) makes the same file for iCloud. Whichever ticket comes second keeps the file as it is.

The permission text covers both applets, so Comfort Zone changes nothing here.

### Opening Orchard's settings (#242)

`AppletContext.openSystemSettings()` opens Orchard's notification settings, one level under the page with the Home switch. So `AppletContext` gets `openAppSettings()`: "Opens Orchard's page in the Settings app, where the user allows what Orchard may use, such as Home data." `Platform` gets the live call, inside `#if os(iOS)`, with `UIApplication.openSettingsURLString`. The shell's `AppletHost` gives it to each applet. Comfort Zone uses it too.

### The applet (#243 to #247)

The id is `homekitbrowser`. The module is `OrchardKit/Sources/Applets/HomeKitBrowser`, with the target and type `HomeKitBrowserApplet`. The tile is "HomeKit Browser", with the symbol `homekit` and the tint `.teal`. It has no capabilities, runs on all three platforms, and does not sync. It depends on `AppletKit`, `Platform`, `DesignSystem`, `HomeKitClient` and TCA.

**Root** (`Root/`). The `.task` of the root view starts an effect that reads `homes()` until the view goes. Nothing reads it before the root appears. The first row that matches shows:

| State | When | On screen |
| --- | --- | --- |
| Loading | No update yet | A `ProgressView` with "Loading…" |
| No access | `denied` or `restricted` | `EmptyState`: "No Access to Home Data", "Orchard needs access to your Home data to show your homes. You can allow it in Settings.", and the button "Open Settings", which calls `openAppSettings()` |
| No homes | `authorized` with no home | `EmptyState`: "No Homes", "Homes that you add in the Home app show here." |
| The browser | A home is chosen | The split view of the chosen home |

**The chosen home.** The first choice is the home in `selection.v1`, when the update has it. Then the home with `isPrimary`, then the first home. An update keeps the chosen home while it exists. When it goes, the same rule chooses again. Each change of the chosen home saves `selection.v1` through `\.keyValueStore`, as the old app saves each change. The value is `HomeSelection`, `{"homeID": "<UUID>"}`. It never syncs. A value that does not decode moves aside in the store, and the primary home opens.

**Toolbar.** The home menu is a `Picker` of the homes, in HomeKit's order. Its label is the chosen home's name with `house`. It is at the `.navigation` placement, at the leading end. The Snapshot menu is at `.primaryAction` (#249). Both placements exist on every platform, so the applet needs no platform check. #197 decides how the shell's Close button and a leading control share the top left corner. This plan does not work around it.

**The tree** (`Browser/`). `BrowserTree.items(for: Home) -> [TreeItem]` is pure. The state keeps its result, and makes it again only when the home changes.

| Level | Children | Display name | Symbol |
| --- | --- | --- | --- |
| Home (the title, not a row) | Its rooms and its zones, in one list | `name` | `house` |
| Room | Its accessories, found by id in `home.accessories` | `name` | `door.left.hand.open` |
| Zone | Its rooms | `name` | `square.stack.3d.up` |
| Accessory | Its services | `name` | `sensor` |
| Service | Its characteristics | `name`, or its friendly type when the name is empty | `gearshape.2` |
| Characteristic | None. Its value shows under its name. | `localizedDescription` | `waveform.path` |

- Each level is sorted by display name with `localizedStandardCompare`, then by kind in the order of the table, then by id. So equal names have a fixed order.
- An item's id is its path from the home: `<kind>-<UUID>` for each level, joined with `/`. A room under the home and the same room under a zone are two items.
- The friendly type of a service is the part of `serviceType` after its last full stop, as `HKNode.friendlyServiceType` does.
- A characteristic's value is the newest one from a watch, else its `value`, else "—".
- A home with no rooms and no zones shows `EmptyState`: "Empty", "Nothing to show."
- With no selection, the detail column shows `EmptyState`: "Select a Node", "Pick a room, accessory, service, or characteristic to inspect it."
- On an iPhone, `NavigationSplitView` collapses, and the details open over the tree.
- When the home changes, the selection stays while its item exists.

**Live values.** A characteristic row that appears starts `watch([id])`, with the item's id as its cancel id. When the row disappears, its effect is cancelled. A characteristic under two paths has two watchers, and the hub shares the notification. A snapshot watches nothing.

**Details** (`Details/`). `NodeDetails.sections(for:in:values:) -> [DetailSection]` is pure. The first section is Identity: Name, Type and Unique ID. Then:

| Kind | Sections and rows |
| --- | --- |
| Home | Home: Rooms, Zones and Accessories (counts), Users (the current user's name), Primary |
| Room | Room: Accessories (count) |
| Zone | Zone: Rooms (count), then one "Room" row for each room's name, in name order |
| Accessory | Accessory: Manufacturer, Model, Firmware, Category, Room, Reachable, Bridged, Blocked, Services (count) |
| Service | Service: Type (the friendly type), Type UUID, Primary, User Interactive. Then "Characteristics (N)": one row for each, with its value |
| Characteristic | Characteristic: Type UUID, Value. Metadata: Format, Units, Min, Max, Step, Max Length and Description, each only when it has a value, and no section when none has. Permissions: Read, Write, Notify, Hidden |

- Booleans show "Yes" or "No". A missing value shows "—". A number of the metadata shows Swift's text of its `Double`, such as `10.0`, as the old snapshot view does.
- Unique ID, Type UUID and each value have `textSelection(.enabled)`, so they can be selected and copied.
- These rows join the old app's two lists. Its live view had no Primary for a home and no Room for an accessory. With one model, both modes show both.
- A selected characteristic watches its value, and a selected service watches all its characteristics. One cancel id belongs to the details, and a new selection cancels it.

**Search.** `.searchable` on the tree column, with the prompt "Search". A query of only spaces shows the tree. Otherwise `TreeSearch.results(in:matching:)` walks the tree from the home, the home included, and keeps each item whose display name contains the trimmed query, by `localizedCaseInsensitiveContains`, in tree order. A result shows its symbol, its name, and the names of its parents from the home down, joined with " › ". With no result, the column shows `ContentUnavailableView.search(text:)`. A result has the id of its tree item, so a tap shows its details.

### Snapshots (#248, #249)

**The format** stays the old one, field for field, in `Snapshots/HomeKitSnapshot.swift`: `HomeKitSnapshot` (`capturedAt`, `appVersion`, `deviceLocalUUIDsNotice`, `home`), `HomeSnapshot`, `RoomSnapshot`, `ZoneSnapshot`, `AccessorySnapshot`, `ServiceSnapshot` and `CharacteristicSnapshot`. They keep the names, types and optionals of the old file, and synthesized `Codable`, so a missing optional field is left out. The encoder uses `.prettyPrinted`, `.sortedKeys`, `.withoutEscapingSlashes` and ISO 8601 dates. The notice is the old text, word for word.

**Export.** `SnapshotConversion.snapshot(of:values:capturedAt:appVersion:)` follows `HomeKitSnapshotCapture.swift`:

- Rooms, zones and accessories are in name order, and so are a zone's `roomNames`. Services, characteristics and a room's `accessoryIdentifiers` keep HomeKit's order.
- `roomName` is the name of the room whose `accessoryIDs` has the accessory, or none.
- `friendlyType` is the friendly type. `properties` lists `readable`, `writable`, `notify` and `hidden`, in this order, for each one that is true.
- Each `value` is the text of the newest value from a watch, else of the characteristic's `value`, else none.
- `capturedAt` comes from `\.date.now`. `appVersion` is "<version> (<build>)" from the bundle, with "?" for a missing part.
- The file name is `HomeKitSnapshot-<name>-<yyyy-MM-dd-HHmm>.json`. `<name>` is the home's name, with each run of characters that are not letters or digits made one `-`, and no `-` at either end. The time is local, with `en_US_POSIX`, from `\.date`, `\.calendar` and `\.timeZone`.
- Export always exports the live chosen home, also while a snapshot is open, as the old app does. It is in the menu only when a live home is chosen.

**Open.** `SnapshotConversion.home(from:) throws -> Home`:

- Each id must be a UUID, or the file is not a snapshot.
- A room's accessories are found by id in `accessories`. An id with no accessory is left out.
- A zone has each room whose name is in its `roomNames`. So two rooms with one name do not crash.
- An accessory's `roomID` is the first room with its `roomName`.
- A value becomes `CharacteristicValue(text:)`, with no number and no string.

The open snapshot uses the same tree, search and details, and watches nothing. A banner over the tree shows "Viewing Snapshot", the file name on one line with its middle cut, and the button "Return to Live". Its fill is a new `DesignSystem` color, `noticeFill`: yellow at 18 percent, as the old banner has. Return to Live shows the live tree with no selection and no search. A new snapshot replaces the open one. Choosing a home keeps the snapshot open, as in the old app.

**Files.** `SnapshotFilesClient` in `Clients/` has `read(URL) async throws -> Data`, which starts and stops security-scoped access around the read, and `appVersion() -> String`. A file that the user picks is not the applet's storage, so this client is not in `Platform`. The applet keeps no copy and writes nothing in its sandbox. Export uses `fileExporter` with a small `FileDocument` that holds the encoded bytes. The reducer makes the bytes; the view only presents them. Both accept `.json` only, as the old app does.

**When a file does not open,** an alert "Could Not Open the Snapshot" gives the reason: "The file could not be read." when the read fails, or "The file is not a HomeKit snapshot." when it does not decode. The view on screen stays. A failed export shows "Could Not Export the Snapshot" with "The file could not be saved." A cancel shows nothing.

### Names stay private

The names of a home, its rooms, zones, accessories and services, and of its current user, are personal data, and the repo is public.

- No log in `HomeKitClient` or the applet has a name. Logs have ids and error codes only.
- Tests and fixtures use the invented home of *Test home*. Never put a real snapshot, a screenshot with real names, or a real id in an issue, a PR or a test.
- A snapshot leaves the app only when the user exports it, to a place that the user picks.

### Test home

`HomeKitBrowserAppletTests/InventedHome.swift` builds one invented home, "Maple House", with fixed UUIDs. #245 adds it, and the later tickets use it.

- Rooms: Kitchen, Hall, Study, and Garage with no accessories.
- Zones: Downstairs (Kitchen and Hall) and Upstairs (Study).
- Accessories: Hall Light (a Lightbulb service with Power State and Brightness), Study Thermostat (a Thermostat service with Current Temperature, Target Temperature and Current Heating Cooling State, with metadata), Front Door Lock (bridged, not reachable), and an accessory with a service that has no name.

`HomeKitClientTests` make the small homes that they need inline. Comfort Zone makes its own home with its own devices.

### Privacy manifest

No change. HomeKit data stays on the device, and a snapshot leaves it only when the user exports it, so Apple does not count it as collected. No ticket uses a required reason API: the file name uses `\.date`, not file dates. `make lint` checks each ticket anyway.

## Assumptions

Brian can change any of these in review.

1. **One model for live homes and snapshots.** A snapshot becomes `HomeKitClient`'s values, so the details of both modes show the rows of both old lists.
2. **The tile** is `homekit` in teal. The spec names neither.
3. **`AppletContext.openAppSettings()` is new** (#242). The call that exists opens the notification settings.
4. **A build flag, `OrchardHomeKit`,** keeps the local Mac build, which cannot have the HomeKit entitlement, from making a home manager. There the applet shows No access. No build for users shows it.
5. **Export always exports the live home,** also while a snapshot is open, as the old app does.
6. **The root link changes nothing in an open applet.** An open snapshot and the selection stay.
7. **With no last used home and no primary home, the first home opens.** The old app showed "Select a Home". HomeKit makes one home primary whenever a home exists, so this is rare.
8. **Accessories in no room are not in the tree,** as in the old app. HomeKit keeps them in the room for the entire home, which is not in `rooms`. See *Later*.
9. **A file that does not open gives one of two fixed reasons,** not the system's text, which can name a path.
10. **The manifest has no HomeKit capability.** The spec does not ask for one, and the app declares HomeKit for both applets. #241's tests check the app's files.
11. **The tickets use American spelling,** the rule that #196 adds.

## Open questions

None.

## Brian's prerequisites

**Before the tickets are filed:**

- [ ] Add `homekitbrowser` to the Project's Applet field. Today it has `counter`, `quotes`, `shell`, `pear` and `platform`.

**#238:**

- [ ] Start it in a normal session, because workers may not edit `AGENTS.md` or `.claude/`. It is assigned to you.

**Before you approve #241:**

- [ ] In Certificates, Identifiers & Profiles, turn on HomeKit for the App ID `net.brianpartridge.orchard`, if Xcode Cloud has not done it. The Mac Catalyst build uses the same App ID. Without it, Xcode Cloud cannot sign the first build of `main` after #241 merges.

**Until #249 merges:**

- [ ] Keep `pear-robot`'s read access to `brianpartridge/homekitbrowser`.

**After #249 ships, on an iPhone, an iPad and the Mac:**

- [ ] Launch Orchard: no Home question. Open HomeKit Browser: the question shows once.
- [ ] Your home opens as a tree. Turn a light on in the Home app: its value changes in the tree and in the details, with no refresh.
- [ ] Search for a characteristic: the result shows its path, and a tap shows its details.
- [ ] Export a snapshot, then open it: the same tree, with the banner. Return to Live. A snapshot from the old app opens too.
- [ ] Turn off Home for Orchard in Settings, and open the applet: No access. Open Settings goes to Orchard's page with the Home switch. On the Mac, note where it goes.
- [ ] With two homes, the menu switches homes, and the choice stays after a relaunch.
- [ ] The app from `make build-mac` starts, and the applet shows No access there.
- [ ] The shell's Close button and the home menu do not cover each other. If they do, add it to #197.

## Tickets

"Owned" marks a PR that changes a code-owned path and needs Brian's approval. Size S means one module and about 200 lines. Risk follows the `plan-tickets` skill. As in plans 0000 and 0001, "touches persistence" means "creates or changes a stored format": #244 adds `selection.v1`, and #248 is the format of files that users keep. `HomeKitClient` is a foundation module beside `Platform`, so #239 and #240 are `high` too.

| Issue | Title | Size | Risk | Modules | Blocked by | Owned |
| --- | --- | --- | --- | --- | --- | --- |
| #238 | Module rules for HomeKitClient | M | high | AgentRules, CI | none | yes |
| #239 | HomeKitClient: values, homes and watches | M | high | HomeKitClient | none | no |
| #240 | HomeKitClient: the live HomeKit backend | M | high | HomeKitClient | #239 | no |
| #241 | HomeKit in the app | M | high | App, CI | none | yes |
| #242 | Open Orchard's settings from an applet | M | high | AppletKit, Platform, Shell | none | no |
| #243 | HomeKit Browser skeleton | M | low | HomeKitBrowserApplet, AppletRegistry | none | no |
| #244 | HomeKit Browser: homes, access and the home menu | M | high | HomeKitBrowserApplet | #239, #241, #242, #243 | no |
| #245 | HomeKit Browser: the tree with live values | M | low | HomeKitBrowserApplet | #244 | no |
| #246 | HomeKit Browser: details | M | low | HomeKitBrowserApplet | #245 | no |
| #247 | HomeKit Browser: search | S | low | HomeKitBrowserApplet | #245 | no |
| #248 | HomeKit Browser: the snapshot format | M | high | HomeKitBrowserApplet | #246 | no |
| #249 | HomeKit Browser: export and open snapshots | M | low | HomeKitBrowserApplet, DesignSystem | #247, #248 | no |

Priorities: #238 to #242 are P1, because Comfort Zone needs them too. #243 to #249 are P2. The Applet field is `shell` for #238 and #241, `platform` for #239, #240 and #242, and `homekitbrowser` for #243 to #249. #243 to #247 and #249 get `ui:small`, and their Design field says that the old app's screens are the design.

### #238. Module rules for HomeKitClient

- **Summary:** Add `HomeKitClient` to the rules that every worker follows and that CI checks: only the HomeKit applets use it, and only it imports HomeKit.
- **Acceptance criteria:**
  - [ ] `AGENTS.md` has `OrchardKit/Sources/HomeKitClient` in the repo map. Non-negotiable 2 says that only `HomeKitClient` imports HomeKit, and that only the HomeKit applets import `HomeKitClient`.
  - [ ] The `orchard-architecture` skill has a row for `HomeKitClient` in its table of targets, and its applet row allows `HomeKitClient` for an applet whose spec uses HomeKit. Step 3 of the `new-applet` skill says the same.
  - [ ] `.github/copilot-instructions.md` names an import of HomeKit outside `HomeKitClient` as a sandbox break.
  - [ ] `check-deps.sh` fails when a regular target other than `HomeKitBrowserApplet` or `ComfortZoneApplet` depends on `HomeKitClient`, and when `HomeKitClient` depends on another module of the package. Test targets may depend on it.
  - [ ] `lint-sandbox.sh` fails on `import HomeKit`, also with `@preconcurrency` or indented under `#if`, outside `OrchardKit/Sources/HomeKitClient`. `import HomeKitClient` passes.
  - [ ] `make lint` passes on `main` as it is.
- **Test plan:** `Scripts/tests/test_lints.py`: `only_the_homekit_applets_may_depend_on_homekitclient`, `a_test_target_may_depend_on_homekitclient`, `homekitclient_depends_on_no_module`, `homekit_is_imported_only_in_homekitclient`, `an_indented_preconcurrency_import_of_homekit_fails`, `an_applet_may_import_homekitclient`.
- **Notes:**
  - **Brian starts this in a normal session,** because workers may not edit `AGENTS.md` or `.claude/`. Assign it to him.
  - Take the words from *HomeKitClient* in this plan. The rules hold before the module exists, so this ticket does not wait for #239.
  - `ComfortZoneApplet` goes in the list now, so that spec 0003 needs no second change of the rules.
  - The other lint rules stay on for `HomeKitClient`: it is not `Platform`, so raw storage and platform checks are banned there too. `canImport(HomeKit)` is not a platform check for the lint.

### #239. HomeKitClient: values, homes and watches

- **Summary:** Add the `HomeKitClient` module: the value types, the `\.homeKit` client, and the hub that starts HomeKit on first use and shares one notification between watchers. Its live client has no HomeKit yet.
- **Acceptance criteria:**
  - [ ] The types and calls of *HomeKitClient* exist, are `Sendable`, and build for iOS, Mac Catalyst and the macOS host.
  - [ ] Making the live client starts nothing. The first `homes()` or `watch(_:)` starts the backend once, also when two calls come at the same time.
  - [ ] A second caller of `homes()` gets the newest update at once, and then each new one.
  - [ ] Two watchers of one characteristic turn its notification on once. It goes off when the last one stops, and not before.
  - [ ] A watch gives each value that it read first, then each change from HomeKit. A read or a notification change that fails is logged by id, and the watch goes on.
  - [ ] `CharacteristicValue(homeKitValue:)` keeps `String(describing:)` of the value as its text.
  - [ ] The client has no call that writes.
- **Test plan:** `HomeKitHubTests`, with the in-memory backend: `makingTheHubStartsNothing()`, `theFirstCallStartsTheBackendOnce()`, `twoFirstCallsStartItOnce()`, `aSecondCallerGetsTheNewestHomes()`, `eachChangeReachesEveryCaller()`, `twoWatchersShareOneNotification()`, `theLastWatcherTurnsTheNotificationOff()`, `aWatchReadsEachValueFirst()`, `aValueChangeReachesOnlyItsWatchers()`, `aFailedNotificationChangeKeepsTheWatch()`, `aFailedReadKeepsTheWatch()`. `CharacteristicValueTests`: `aNumberKeepsItsText()`, `aBooleanIsANumber()`, `textStaysText()`, `dataShowsAsTheOldAppShowsIt()`, `aSnapshotValueHasOnlyText()`. `HomeKitClientTests`: `theUnavailableBackendGivesRestrictedAccess()`.
- **Notes:**
  - Add the target, its product and `HomeKitClientTests` to `OrchardKit/Package.swift` with the pfw-spm skill, with the settings that `Platform` has. Add the test target to `Orchard.xctestplan`.
  - Read `HomeKitStore.swift`, `SubscriptionManager.swift` and `HomeKitExtensions.swift` of the old app. The hub replaces them.
  - `HomeKitHub` and `HomeKitBackend` are internal. The tests use `@testable import`, as other test targets do.
  - Each stream's `onTermination` tells the hub, which then counts down. The in-memory backend sends each `setNotifications` and `read` call on a stream, so a test awaits the call it expects.
  - Log with `Logger(subsystem: "net.brianpartridge.orchard", category: "_homekit")`, ids only.
  - Nothing uses the module yet, so `main` is the same for users after this merges.

### #240. HomeKitClient: the live HomeKit backend

- **Summary:** Connect the hub to HomeKit: one home manager, its delegates, the homes as values, reads and notifications, only when the app says that the build has HomeKit.
- **Acceptance criteria:**
  - [ ] Behind `#if canImport(HomeKit)`, `HomeKitBackend.live` owns the one `HMHomeManager` and makes it in `start()`, never before.
  - [ ] It makes no home manager unless `Info.plist` has `OrchardHomeKit` = `YES`. Without it, and on the macOS host, the live client is `unavailable`.
  - [ ] Each delegate callback of `HomeKitStore.swift` that changes the structure, a name or reachability sends a new `HomesUpdate`. A value change sends a `CharacteristicUpdate`.
  - [ ] The access follows the table in *The live backend*.
  - [ ] On a characteristic it calls only `readValue()` and `enableNotification(_:)`. No code in the module changes a home.
  - [ ] `make build` and `make build-mac` pass, and the host tests still pass.
- **Test plan:** The adapter runs only on a device, so it stays thin, and the parts that can run on the host are functions. `HomeKitFlagTests`: `yesTurnsHomeKitOn()`, `noKeepsItOff()`, `aMissingKeyKeepsItOff()`, with the flag read from an `Info.plist` dictionary. `HomeKitAccessTests`: `anUndeterminedStatusSendsNothing()`, `restrictedComesFirst()`, `determinedWithoutAuthorizationIsDenied()`, `authorizedWaitsForTheHomes()`, with the status as three Booleans. Brian checks the rest on devices after #244 (*Brian's prerequisites*).
- **Notes:**
  - Copy the list of delegate callbacks from `HomeKitStore.swift`. HomeKit calls them on the main queue, so the old `nonisolated` methods use `MainActor.assumeIsolated`. Keep that, with a comment that says why it is safe.
  - Read the whole graph again on each change, as the old `refreshHomes()` does. Keep a map from id to `HMCharacteristic` for `read` and `setNotifications`.
  - `roomID` is the room in `home.rooms` that lists the accessory, as the old capture finds it. Do not use `accessory.room`, which can be the room for the entire home.
  - Read `minimumValue`, `maximumValue` and `stepValue` as `Double`, and `maxLength` as `Int`, as the old capture does. The properties are the four `HMCharacteristicProperty…` constants. Values go through `CharacteristicValue(homeKitValue:)`.
  - Use `@preconcurrency import HomeKit`. An `@unchecked Sendable` needs a comment that proves it safe.
  - Nothing links this into the app until #244 adds the applet's dependency.

### #241. HomeKit in the app

- **Summary:** Give the app what HomeKit needs: the entitlement, the permission text, the Mac sandbox key for Home data, and the flag that turns the live client on. Keep the local Mac build able to start.
- **Acceptance criteria:**
  - [ ] The files have the changes in *The app target*.
  - [ ] `make build-mac` uses `App/OrchardLocal.entitlements`, which has no HomeKit key, and `ORCHARD_HOMEKIT=NO`.
  - [ ] `make verify` passes in CI. Neither build needs a certificate.
  - [ ] No code that runs at launch changes.
  - [ ] The app from `make build-mac` starts on the Mac mini and shows the launcher. Brian checks this on the PR, because a worker cannot start an app.
- **Test plan:** `Scripts/tests/test_ci_scripts.py`: `info_plist_explains_home_data` (the text of the spec), `info_plist_turns_homekit_on`, `entitlements_allow_homekit`. `Scripts/tests/test_makefile.py`: `local_mac_build_has_no_homekit`.
- **Notes:**
  - **Brian approves this PR only after the #241 part of *Brian's prerequisites*.** Xcode Cloud signs the next build of `main` with this entitlement.
  - Write the keys as Xcode's Signing & Capabilities editor writes them. If it adds another key for HomeKit on Mac Catalyst, add it too, and say so in the PR.
  - Plan 0001 (#204) also makes `App/OrchardLocal.entitlements`. If the file exists when you start, keep it, and check that it has no HomeKit key. If not, create it with the App Sandbox and user-selected files, and add `CODE_SIGN_ENTITLEMENTS=App/OrchardLocal.entitlements` to `MAC_SETTINGS`. The `Makefile` is code-owned.
  - If the iOS simulator build in CI asks for a profile because of the entitlement, stop and ask. Do not remove the entitlement.

### #242. Open Orchard's settings from an applet

- **Summary:** Add `AppletContext.openAppSettings()`, which opens Orchard's page in the Settings app, where the Home switch is. HomeKit Browser and Comfort Zone call it from their No access screen.
- **Acceptance criteria:**
  - [ ] `AppletContext` has `openAppSettings`, with the doc comment in *Opening Orchard's settings*.
  - [ ] An applet's call reaches the live call in `Platform`, which opens `UIApplication.openSettingsURLString`, inside `#if os(iOS)`.
  - [ ] `openSystemSettings()` still opens the notification settings, and Quotes does not change.
  - [ ] A launch still prepares no applet scope.
- **Test plan:** `AppletHostTests`: `theContextOpensTheAppSettings()`, `openSystemSettingsStillOpensNotifications()`.
- **Notes:**
  - `Platform` gets a small SPI client, `AppSettings`, with `open: @MainActor @Sendable () async -> Void`, made as `ShellNotifications.openSettings` is. Its test value reports an issue. Keep it out of `ShellNotifications`, because it is not about notifications.
  - `AppletHost` sets `openAppSettings` in each scope's context, beside `openSystemSettings`.
  - If `openSettingsURLString` does not reach the Home setting on Mac Catalyst, Brian sees it in the device checks. This ticket tries no other URL.

### #243. HomeKit Browser skeleton

- **Summary:** Add the `homekitbrowser` applet: its tile, a root screen on Loading, and its root link.
- **Acceptance criteria:**
  - [ ] The tile "HomeKit Browser" shows with `homekit` in teal, on iPhone, iPad and Mac, after Counter and Quotes.
  - [ ] `orchard://homekitbrowser` opens it. Any other path is not recognized.
  - [ ] The root shows Loading. Nothing asks HomeKit yet.
  - [ ] The applet's `README.md` and its row in `docs/applets.md` exist.
- **Test plan:** `HomeKitBrowserRouteTests`: `theRootRoundTrips()`, `rejectsAnotherPath()`. `HomeKitBrowserRootTests`: `opensOnLoading()`, `theRootLinkChangesNothing()`. `RegistryTests`: `homeKitBrowserIsRegistered()`.
- **Notes:**
  - Follow the `new-applet` skill and *The applet*. Add the targets to `Package.swift` and the test target to `Orchard.xctestplan`. The applet does not depend on `HomeKitClient` yet; #244 adds it.
  - Add the line at the end of `AppletRegistry.all`. #195 keeps the launcher in the registry's order.
  - The README says: no data yet, no capabilities, a budget of 0, no background task, no sync, the root route, and that the applet never changes the home.
  - The row in `docs/applets.md`: `homekitbrowser`, HomeKit Browser, [0002](specs/0002-homekit-browser.md), iPhone, iPad, Mac, 0, None, No.
  - A root link to the open applet changes nothing (assumption 6).

### #244. HomeKit Browser: homes, access and the home menu

- **Summary:** The root follows HomeKit's homes. It shows Loading, No access or No homes, opens the last used home, and lets the user choose another home in the home menu.
- **Acceptance criteria:**
  - [ ] The root reads the homes only after it appears. So the Home question shows when the applet opens, and never at launch.
  - [ ] Each state of *Root* shows with its words. Open Settings calls `openAppSettings()`.
  - [ ] The chosen home follows *The chosen home*, also after an update, and after the chosen home goes.
  - [ ] Choosing a home in the menu shows it and saves `selection.v1`. After a relaunch, it opens again.
  - [ ] Until #245, the browser state shows the chosen home's name as the title, with `EmptyState` and the counts of its rooms, zones and accessories, so that a choice has a visible effect.
  - [ ] The applet reaches HomeKit only through `\.homeKit`.
- **Test plan:** `HomesTests`, with `TestStore` and a fake client: `nothingReadsTheHomesBeforeTheRootAppears()`, `staysLoadingUntilTheFirstUpdate()`, `aDenialShowsNoAccess()`, `restrictedAccessShowsNoAccess()`, `openSettingsAsksTheShell()`, `noHomesShowsNoHomes()`. `ChosenHomeTests`: `opensTheLastUsedHome()`, `opensThePrimaryHomeWithoutALastUsedHome()`, `aLastUsedHomeThatIsGoneOpensThePrimary()`, `opensTheFirstHomeWithNoPrimary()`, `choosingAHomeSavesIt()`, `anUpdateKeepsTheChosenHome()`, `aRemovedHomeChoosesAgain()`, `anUndecodableSelectionOpensThePrimary()`.
- **Notes:**
  - Read `ContentView.swift` and `HomePickerMenu.swift`.
  - The applet now depends on `HomeKitClient`, so the app links HomeKit. That is why this waits for #241.
  - Test with a key-value store from `scope(to: "homekitbrowser")`, as Quotes' tests do.
  - The effect of `.task` has a `CancelID`.
  - Update the README: the states, the home menu, and `selection.v1` under *Data kept*.

### #245. HomeKit Browser: the tree with live values

- **Summary:** Show the chosen home as a tree in a split view, with live values of the characteristics, and let the user select a node.
- **Acceptance criteria:**
  - [ ] The tree follows *The tree*: its levels, order, names, symbols and item ids.
  - [ ] A characteristic row on screen shows its value, which changes when HomeKit reports a change, with no refresh.
  - [ ] A row that leaves the screen stops its watch. Two rows of one characteristic share one notification.
  - [ ] A change of the home makes the tree again and keeps the selection while its item exists.
  - [ ] "Empty" and "Select a Node" show as *The tree* says. On an iPhone, a tap opens the details over the tree.
- **Test plan:** `BrowserTreeTests`, with the invented home: `aHomeHasItsRoomsAndZonesInNameOrder()`, `aZoneHasItsRooms()`, `aRoomHasItsAccessories()`, `aRoomUnderAZoneHasItsOwnID()`, `aServiceWithNoNameShowsItsType()`, `equalNamesKeepAFixedOrder()`, `aHomeWithNoRoomsIsEmpty()`. `BrowserTests`, with `TestStore`: `aRowThatAppearsWatchesItsValue()`, `aRowThatDisappearsStopsItsWatch()`, `aWatchedValueChangesTheRow()`, `aRowWithNoValueShowsADash()`, `aNewHomeKeepsTheSelection()`, `aGoneItemClearsTheSelection()`.
- **Notes:**
  - Read `HKNode.swift`, `TreeNode.swift`, `TreeBrowserView.swift`, `NodeRow.swift` and the sidebar of `BrowserView.swift`.
  - Add `InventedHome.swift` as *Test home* describes.
  - `BrowserFeature` in `Browser/` is a child of the root. Its state has the home, the items, `values: [UUID: CharacteristicValue]`, the selection and `isLive`. #249 makes a second one for a snapshot.
  - Use `List(items, children: \.children, selection:)`. Rows send `rowAppeared` and `rowDisappeared` as view actions, and the view holds no logic.
  - Until #246, the detail column shows the selected item's name and type.
  - Update the README.

### #246. HomeKit Browser: details

- **Summary:** Show the details of the selected node: its identity, the fields of its kind, and live values that can be selected and copied.
- **Acceptance criteria:**
  - [ ] Each kind shows the sections and rows of *Details*, with "Yes", "No" and "—".
  - [ ] Unique ID, Type UUID and each value can be selected and copied.
  - [ ] A selected characteristic, or each characteristic of a selected service, shows its live value. The watch stops when the selection changes.
  - [ ] Metadata shows only the rows that have a value, and is not there when none has.
- **Test plan:** `NodeDetailsTests`, with the invented home: `aHomeShowsItsCountsAndUser()`, `aRoomShowsItsAccessories()`, `aZoneNamesItsRooms()`, `anAccessoryShowsItsRoomAndFlags()`, `aServiceListsItsCharacteristicsWithValues()`, `aCharacteristicShowsMetadataAndPermissions()`, `metadataWithoutValuesHasNoSection()`, `aWatchedValueReplacesTheStoredOne()`. `BrowserTests`: `selectingACharacteristicWatchesIt()`, `selectingAServiceWatchesItsCharacteristics()`, `aNewSelectionStopsTheOldWatch()`.
- **Notes:**
  - Read `NodeDetailView.swift`, and the `sections(for:)` functions of `HKNode.swift` and `SnapshotNode.swift`.
  - `Details/NodeDetails.swift` is pure. `Details/DetailView.swift` is a `Form` of `LabeledContent`.
  - The labels show on screen, so they go in the String Catalog.
  - Update the README.

### #247. HomeKit Browser: search

- **Summary:** Search the whole tree by name. Each result shows its path, and a tap shows its details.
- **Acceptance criteria:**
  - [ ] Search follows *Search*: the trimmed query, in any case, from the home down, in tree order, with the path joined by " › ".
  - [ ] A query of only spaces shows the tree. With no result, the system's empty state for a search shows.
  - [ ] A tap on a result shows the same details as its tree item.
- **Test plan:** `TreeSearchTests`, with the invented home: `findsACharacteristicByName()`, `aResultShowsItsPath()`, `ignoresCase()`, `trimsTheQuery()`, `aQueryOfSpacesFindsNothing()`, `findsTheHome()`, `findsARoomUnderTheHomeAndUnderItsZone()`. `BrowserTests`: `typingShowsResults()`, `selectingAResultShowsItsDetails()`, `clearingTheQueryShowsTheTree()`.
- **Notes:** Read `search` and `walk` in `TreeNode.swift`, and `TreeBrowserView.swift`. The results are in the state, made again when the query or the home changes. Update the README.

### #248. HomeKit Browser: the snapshot format

- **Summary:** Add the snapshot format of the old app, and turn a home into a snapshot and a snapshot into a home. Nothing on screen changes.
- **Acceptance criteria:**
  - [ ] The types, the encoder and the decoder follow *The format*.
  - [ ] An invented file in the old app's format decodes into the home that the test expects.
  - [ ] A home made into a snapshot and back gives the same tree and the same details.
  - [ ] The encoded JSON has the keys and values that the old app writes for the same home.
  - [ ] The file name follows *Export*.
  - [ ] A file that is not JSON, or has an id that is not a UUID, gives "The file is not a HomeKit snapshot." Two rooms with one name do not crash.
- **Test plan:** `SnapshotFormatTests`: `aSnapshotFromTheOldAppOpens()`, `aHomeRoundTripsWithTheSameTree()`, `exportHasTheOldKeysAndValues()`, `aMissingOptionalIsLeftOut()`, `theNoticeIsTheOldText()`. `SnapshotConversionTests`: `exportSortsAsTheOldApp()`, `exportUsesTheNewestValues()`, `aZoneFindsItsRoomsByName()`, `twoRoomsWithOneNameDoNotCrash()`, `anUnknownAccessoryIDIsLeftOut()`, `aBadIDIsNotASnapshot()`, `textThatIsNotJSONIsNotASnapshot()`. `SnapshotFileNameTests`: `theNameHasTheHomeAndTheLocalTime()`, `otherCharactersBecomeOneDash()`.
- **Notes:**
  - Read `HomeKitSnapshot.swift`, `HomeKitSnapshotCapture.swift`, `HomeKitSnapshotDocument.swift` and `SnapshotNode.swift`.
  - The code goes in `Snapshots/`. `CharacteristicValue(text:)` is from #239.
  - The fixture is `Fixtures/OldAppSnapshot.swift`: the JSON as text, written by hand in the old format, for the invented home. It has a home with every field, an accessory in no room, a characteristic with no value, and one with no metadata. Never use a real snapshot.
  - `exportHasTheOldKeysAndValues()` compares parsed JSON, not bytes, so a change of spaces in Foundation does not fail it.
  - The round trip compares `BrowserTree.items(for:)` from #245 and `NodeDetails.sections(for:in:values:)` from #246, so this waits for #246.
  - Update the README: the format, and that the applet keeps no snapshot.

### #249. HomeKit Browser: export and open snapshots

- **Summary:** Add the Snapshot menu. Export Snapshot saves the live home to a file that the user picks. Open Snapshot shows a file in the same tree, search and details, with a banner and Return to Live.
- **Acceptance criteria:**
  - [ ] The Snapshot menu has "Export Snapshot…" when a live home is chosen, and "Open Snapshot…".
  - [ ] Export shows the system's save sheet with the file name of *Export*, and the file holds the live home with the newest values.
  - [ ] Open shows the snapshot's tree with the banner of *Open*. Search and details work, and nothing is watched. Return to Live shows the live tree with no selection and no search.
  - [ ] A file that does not open shows the alert with its reason, and the view on screen stays. A failed export shows its alert. A cancel shows nothing.
  - [ ] The applet writes nothing in its sandbox and keeps no snapshot.
- **Test plan:** `SnapshotTests`, with `TestStore` and a fake `SnapshotFilesClient`: `exportMakesTheFileOfTheLiveHome()`, `exportWhileASnapshotIsOpenUsesTheLiveHome()`, `openingShowsTheSnapshot()`, `aSnapshotWatchesNothing()`, `returnToLiveClearsTheSelectionAndSearch()`, `aSecondSnapshotReplacesTheFirst()`, `choosingAHomeKeepsTheSnapshot()`, `anUnreadableFileKeepsTheView()`, `aFileThatIsNotASnapshotKeepsTheView()`, `aFailedExportShowsItsAlert()`, `aCancelShowsNothing()`.
- **Notes:**
  - Read `BrowserView.swift`: the menu, `fileExporter`, `fileImporter`, the banner and `loadSnapshot(from:)`.
  - `SnapshotFilesClient` is in *Files*. Its test value fails the test.
  - Add `noticeFill` to `DesignSystem/Colors.swift`.
  - The PR says what changes on screen. Update the README.

## Coverage

| Spec | Requirement | Where |
| --- | --- | --- |
| Scope | Browse the tree of one home, with live values | #244, #245 |
| Scope | Search the tree by name | #247 |
| Scope | The details of each node | #246 |
| Scope | Export a snapshot, and open one | #248, #249 |
| Scope | `HomeKitClient`, shared with Comfort Zone | #238, #239, #240 |
| HomeKitClient | `Sendable` value types; no HomeKit class leaves the module | #239 |
| HomeKitClient | A stream of homes and the permission, new on each change | #239, #240 |
| HomeKitClient | Read, and watch with one shared notification | #239, #240 |
| HomeKitClient | Writes | Comfort Zone, as the spec says |
| HomeKitClient | The live client behind `#if canImport(HomeKit)`; the rest runs on the host | #239, #240 |
| HomeKitClient | One home manager, made by the first HomeKit applet that opens, never at launch | #239, #240, #244 |
| HomeKitClient | The module rules in `AGENTS.md`, the skill and `check-deps.sh` | #238 |
| App target | The entitlement, the permission text and the Mac key for Home data | #241 |
| Browser | The split view; the details over the tree on an iPhone | #245 |
| Browser | The levels of the tree, in name order, with live values | #245 |
| Browser | Search with the path of each result | #247 |
| Browser | Details; ids and values selected and copied; metadata and permissions | #246 |
| Browser | The home menu: last used, then primary | #244 |
| Browser | The Snapshot menu, the banner and Return to Live | #249 |
| Other states | Loading, No permission with a button to Settings, No homes | #242, #244 |
| Other states | A file that does not open, with the reason; the view stays | #248, #249 |
| Data | `selection.v1`, never synced, kept across an update | #244 |
| Data | No database | Nothing to build |
| Data | No names in logs; a snapshot leaves only by an export | #239, #240, #249, *Names stay private* |
| Data | The snapshot format stays the same | #248 |
| Deep links | `orchard://homekitbrowser`, and no link to a node | #243 |
| Notifications | None | Nothing to build |
| Assumptions | Brian adds HomeKit to the App ID | *Brian's prerequisites* |

| Acceptance criterion of the spec | Tests | Device check |
| --- | --- | --- |
| The tile opens my home as a tree, on iPhone, iPad and Mac | `homeKitBrowserIsRegistered()`, `aHomeHasItsRoomsAndZonesInNameOrder()` | yes |
| A light turned on in the Home app changes on screen with no refresh | `eachChangeReachesEveryCaller()`, `aWatchedValueChangesTheRow()` | yes |
| Search finds a characteristic by name and shows where it is | `findsACharacteristicByName()`, `aResultShowsItsPath()` | yes |
| An exported snapshot opens with the same tree; one from the old app opens too | `aHomeRoundTripsWithTheSameTree()`, `aSnapshotFromTheOldAppOpens()`, `openingShowsTheSnapshot()` | yes |
| A refused permission says how to change it | `aDenialShowsNoAccess()`, `openSettingsAsksTheShell()`, `theContextOpensTheAppSettings()` | yes |
| Launching does not ask for the permission; opening the applet does | `makingTheHubStartsNothing()`, `nothingReadsTheHomesBeforeTheRootAppears()`, `launchPreparesNoApplet()` (kept) | yes |
| Nothing in the applet changes my home | No write call in `HomeKitClient` (#239, #240); `homekit_is_imported_only_in_homekitclient` (#238) | no |
| The host tests cover the tree, search, details and snapshots with an invented home | The tests of #245 to #249, with `InventedHome.swift` | no |

## Filing

- Create one epic, "HomeKit Browser", with links to the spec and this plan, and 12 sub-issues in the order of the table.
- Every ticket starts in Ready. No ticket needs design. pear waits for the blockers itself.
- Assign #238 to Brian. pear skips a ticket with an assignee.
- Use `--body-file` for every body.

## Risks

- **HomeKit runs only on a device.** The host tests compile the live backend of #240 out. It stays thin, and the hub's logic is tested with the in-memory backend. Brian checks the rest on devices.
- **A missing permission text.** iOS ends an app that makes a home manager without `NSHomeKitUsageDescription`, and App Store Connect can refuse a build that links HomeKit without it. #244 is the first ticket that links HomeKit into the app, and it waits for #241. The flag also keeps the home manager off until #241 is on `main`.
- **Signing.** Xcode Cloud cannot sign `main` after #241 when the App ID has no HomeKit. Brian checks the App ID first.
- **The local Mac build.** With the HomeKit entitlement, it would not start. #241 gives it its own entitlements and the flag. Plan 0001 changes the same lines. pear runs the two tickets one after the other, because both touch `App` and `CI`.
- **Names in a public repo.** A real snapshot or log in an issue, a PR or a test would publish Brian's home. Tests use an invented home, and logs have no names.
- **The top left corner.** On an iPhone, the home menu is where the shell's Close button is. #197 decides the fix for every applet. Until then they can overlap.
- **Large homes.** A home can have hundreds of characteristics. Only the rows on screen and the details are watched, and the hub shares the notifications. The graph is read again on each change of structure.
- **Comfort Zone's needs.** Spec 0003 adds writes and may need more from `HomeKitClient`. The client here is small, and Comfort Zone's plan adds what it needs.
- **`openSettingsURLString` on the Mac** may not reach the Home setting. Brian checks it.

## Later

- **Accessories in no room,** which HomeKit keeps in the room for the entire home (assumption 8).
- **The old app's ideas for polish:** favorite nodes, and a raw JSON view of each node.
- **A HomeKit capability in the manifest,** checked against the app's entitlements, as background tasks are checked against `Info.plist`.
- Non-goals of the spec: any change to HomeKit, the Dashboard (spec 0003), a comparison of two snapshots, a list of saved snapshots, and links to a node.
