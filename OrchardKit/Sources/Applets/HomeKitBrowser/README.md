# HomeKit Browser

Shows what HomeKit knows about a home as a tree: each room, zone, accessory, service and characteristic, with live values. The spec is [`0002-homekit-browser.md`](../../../../docs/specs/0002-homekit-browser.md), and the plan is [`0002-homekit-browser.md`](../../../../docs/plans/0002-homekit-browser.md).

The applet only reads. It never changes the home: it has no call that writes to HomeKit.

## Screens

- **The root** (`Root/`). It follows HomeKit's homes through `\.homeKit` while it is on screen. The `.task` of the root view starts the reading, and it stops when the view goes. Nothing reads the homes before the root appears, so the Home question shows when the applet opens, and never at launch. The first state that matches shows:

  | State | When | On screen |
  | --- | --- | --- |
  | Loading | HomeKit has not answered yet | A `ProgressView` with "Loading…" |
  | No access | Access is `denied` or `restricted` | "No Access to Home Data", with "Open Settings", which opens Orchard's page in the Settings app |
  | No homes | Access is `authorized`, with no home | "No Homes" |
  | The browser | A home is chosen | The split view of the chosen home (see *The browser*) |

- **The browser** (`Browser/`). A `NavigationSplitView`: the tree of the chosen home, with the home's name as its title, beside the details of the selected node. On an iPhone the split view collapses, and a tap opens the details over the tree. With no selection the details show "Select a Node".
- **The tree.** `BrowserTree.items(for:)` is pure, and `BrowserFeature` makes it again only when the home changes. A new version of the home keeps the selection while its item exists; another home starts with none.

  | Level | Children | Name | Symbol |
  | --- | --- | --- | --- |
  | Home (the title, not a row) | Its rooms and its zones, in one list | `name` | `house` |
  | Room | Its accessories | `name` | `door.left.hand.open` |
  | Zone | Its rooms | `name` | `square.stack.3d.up` |
  | Accessory | Its services | `name` | `sensor` |
  | Service | Its characteristics | `name`, or the part of its type after the last full stop when the name is empty | `gearshape.2` |
  | Characteristic | None. Its value shows under its name. | `localizedDescription` | `waveform.path` |

  Each level is in name order (`localizedStandardCompare`), then in the order of the kinds above, then by id. An item's id is its path from the home, `<kind>-<UUID>` for each level joined with `/`, so a room under the home and the same room under a zone are two items. Accessories in no room are not in the tree. A home with no rooms and no zones shows "Empty".
- **Live values.** A characteristic row that comes on screen watches its value through `\.homeKit`, with the item's id as the cancel id, and stops when the row leaves the screen. It shows the newest value from the watch, else the value that HomeKit gave with the home, else "—". The same characteristic under two paths has two watches, and `HomeKitClient` shares one notification between them. A snapshot watches nothing.
- **The details** (`Details/`). `NodeDetails.sections(for:in:values:)` is pure, and `DetailView` shows its sections as a `Form` of `LabeledContent`. The first section is Identity: Name, Type and Unique ID. Then:

  | Kind | Sections and rows |
  | --- | --- |
  | Home | Home: Rooms, Zones and Accessories (counts), Users (the current user's name), Primary |
  | Room | Room: Accessories (count) |
  | Zone | Zone: Rooms (count), then a "Room" row with each room's name, in name order |
  | Accessory | Accessory: Manufacturer, Model, Firmware, Category, Room, Reachable, Bridged, Blocked, Services (count) |
  | Service | Service: Type (the part of its type after the last full stop), Type UUID, Primary, User Interactive. Then "Characteristics (N)": each characteristic with its value, in HomeKit's order |
  | Characteristic | Characteristic: Type UUID, Value. Metadata: Format, Units, Min, Max, Step, Max Length and Description, each only when it has a value, and no section when none has. Permissions: Read, Write, Notify, Hidden |

  Booleans show "Yes" or "No", and a missing value shows "—". A number of the metadata shows Swift's text of its `Double`, such as `10.0`. Unique ID, Type UUID and each characteristic's value can be selected and copied. The rows join the two lists of the old app, so a live home and a snapshot show the same rows.
- **Live values in the details.** A selected characteristic watches its value, and a selected service watches all its characteristics, with one cancel id for the details. A new selection stops the watch. So does a new version of the home that removes the selected item, and one that changes the characteristics of the selected service starts the watch again. A snapshot watches nothing.
- **Search.** The tree column has a search field with the prompt "Search". A query of only spaces shows the tree. Otherwise `TreeSearch.results(in:matching:)` walks the tree from the home, the home included, and keeps each item whose name contains the query without its leading and trailing spaces and line breaks, in any case (`localizedCaseInsensitiveContains`), in tree order. A room under the home and under its zone are two results. Each result shows its symbol, its name, and the names of its parents from the home down, joined with " › ". With no result, the column shows the system's empty state for a search. A result has the id of its tree item, so a tap shows the same details, and a tap on the home shows the home's details. `BrowserFeature` keeps the results, and makes them again when the query or the home changes. Clearing the query shows the tree, and the selection stays. A result row watches nothing.
- **The chosen home.** The home on screen stays while HomeKit has it. Otherwise the applet opens the last used home from `selection.v1`, then the primary home, then the first home. Each change of the chosen home saves `selection.v1`.
- **The home menu** is at the leading end of the toolbar, with the chosen home's name and `house`. It lists the homes in HomeKit's order, and choosing one shows it.
- **The Snapshot menu** is at the `.primaryAction` place of the toolbar, with `doc`. It has "Export Snapshot…" while a live home is chosen, and "Open Snapshot…". See *Snapshots*.

## Snapshots

A snapshot is a JSON file of one home and its values at one time, in the format of the old HomeKit Browser, so that a file from either app opens in the other (`Snapshots/`).

- **The format** is in `HomeKitSnapshot.swift`, field for field as the old app has it: `HomeKitSnapshot` (`capturedAt`, `appVersion`, `deviceLocalUUIDsNotice`, `home`), `HomeSnapshot`, `RoomSnapshot`, `ZoneSnapshot`, `AccessorySnapshot`, `ServiceSnapshot` and `CharacteristicSnapshot`, with synthesized `Codable`. A missing optional field is left out. The encoder uses pretty printing, sorted keys, no escaped slashes and ISO 8601 dates. Each value is text. The ids are HomeKit's, which differ between devices, as the notice in each file says. Users keep these files: never rename a field, change its type or make an optional field required.
- **Export.** `SnapshotConversion.snapshot(of:values:capturedAt:appVersion:)` follows the old capture. Rooms, zones, accessories and a zone's `roomNames` are in name order; services, characteristics and a room's `accessoryIdentifiers` keep HomeKit's order. An accessory's `roomName` is the room that lists it. `friendlyType` is the part of the service type after its last full stop. `properties` lists `readable`, `writable`, `notify` and `hidden`, in this order, for each one that is true. Each `value` is the newest one from a watch, else the one that HomeKit gave with the home, else none.
- **The file name** is `HomeKitSnapshot-<name>-<yyyy-MM-dd-HHmm>.json` (`SnapshotConversion.fileName(homeName:date:timeZone:)`), in local time, with a Gregorian date whatever the device's calendar, as the old app writes it. Each run of characters in the home's name that are not letters or digits becomes one `-`, with no `-` at either end.
- **Open.** `SnapshotConversion.home(from:)` makes the file a `Home`, so the tree, search and details show it as a live home. A file that is not JSON in the format, or with an id that is not a UUID, throws `SnapshotError.notASnapshot`: "The file is not a HomeKit snapshot." A room keeps the accessories that the file has. A zone has each room with a name in its `roomNames`, and an accessory is in the first room with its `roomName`, so a file with two rooms of one name opens. Each value has only its text.
- **Export Snapshot…** makes the snapshot of the live chosen home, with the newest value of each watched characteristic, also while a snapshot is open. `RootFeature` encodes the bytes and the file name, with `\.date`, `\.timeZone` and `SnapshotFilesClient.appVersion()`. The view only gives them to the system's save sheet (`fileExporter`) as a `SnapshotDocument`, for `.json` only.
- **Open Snapshot…** shows the system's file picker (`fileImporter`), for `.json` only. `SnapshotFilesClient.read(_:)` (`Clients/`) reads the picked file once, with security-scoped access around the read. A file that the user picks is not the applet's storage, so the client is not in `Platform`.
- **An open snapshot** shows in the same tree, search and details, as a second `BrowserFeature` that watches nothing. A banner over the tree shows "Viewing Snapshot", the file's name on one line with its middle cut, and "Return to Live", on `noticeFill` from `DesignSystem`. Opening a snapshot clears the live tree's selection and search, and stops the watch of its details, so Return to Live shows the live tree with no selection and no search. A new snapshot replaces the open one. Choosing a home keeps the snapshot open; the menu then exports the new home.
- **When a file does not open,** the alert "Could Not Open the Snapshot" gives one of two fixed reasons, not the system's text, which can name a path: "The file could not be read." when the read fails, or "The file is not a HomeKit snapshot." when it does not decode. What is on screen stays. A save that fails shows "Could Not Export the Snapshot" with "The file could not be saved." A cancel of either sheet shows nothing. Logs have error codes only, never a file name.

| | |
| --- | --- |
| Id | `homekitbrowser` |
| Tile | HomeKit Browser, `homekit`, teal |
| Platforms | iPhone, iPad and Mac |
| Capabilities | None |
| Notification budget | 0 |
| Background tasks | None |
| iCloud sync | No |

## Routes

| Link | Route | Opens |
| --- | --- | --- |
| `orchard://homekitbrowser` | `HomeKitBrowserRoute.root` | The root. In an open applet it changes nothing, so what is open stays. |

Any other path is not recognized, so the shell shows the "Link not recognized" banner.

## Data kept

The applet has no database and no files, and it keeps no snapshot: a snapshot is only in the file that the user picks. Its key-value store keeps one value:

| Key | Value | Syncs |
| --- | --- | --- |
| `selection.v1` | `HomeSelection`, the last chosen home, as `{"homeID": "<UUID>"}` | No |

A value that does not decode moves aside in the store, and the primary home opens.
