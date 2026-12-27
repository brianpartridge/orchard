# Spec 0002: HomeKit Browser

- **Idea:** none. Brian asked for this on 2026-12-27.
- **Applet:** new: `homekitbrowser`
- **Visual score:** 4. The screens exist already in the HomeKit Browser app. See *Design source*.
- **Platforms:** iPhone, iPad, Mac
- **iCloud sync:** no

## Problem

Brian wants to see what HomeKit knows about his home: each room, zone, accessory, service and characteristic, with live values. A separate app does this today. It moves into Orchard as an applet, so that one app has it.

## Scope

- Browse the HomeKit object graph of one home as a tree, with live values.
- Search the tree by name.
- See the details of each node.
- Export a home as a JSON snapshot, and open a snapshot to browse it.
- A new shared module, `HomeKitClient`, that this applet and Comfort Zone (spec 0003) both use.

## Non-goals

- Any change to HomeKit. This applet never writes a value and never renames, adds or removes anything.
- The Dashboard tab of the old app. It is Comfort Zone, in spec 0003.
- A comparison of two snapshots.
- A list of saved snapshots in the app. The user keeps the files.

## The source code

The code is in the private repo `brianpartridge/homekitbrowser`, at commit `65dbe8ea648a0a7f63e49b54e9f46a67143b55b1`. `pear-robot` needs read access before the first ticket starts. Read a file with `gh api repos/brianpartridge/homekitbrowser/contents/<path>?ref=<commit>`.

Copy the behaviour and the logic, and change the structure to Orchard's rules. The old app uses observable stores, system storage calls, previews and a loop that polls. Orchard does not allow these. The old app has no tests, so each ticket adds them.

Orchard is public. Copy source code only. Never copy the git history, a snapshot or a name from a real home. Tests use an invented home.

## The shared module: `HomeKitClient`

A foundation module next to `Platform`, in `OrchardKit/Sources/HomeKitClient`. Only the two HomeKit applets depend on it. It is not in `Platform`, so that the other applets do not link HomeKit.

| Part | What it does |
| --- | --- |
| Value types | `Sendable` types for a home, room, zone, accessory, service, characteristic and its value. No HomeKit class leaves the module. |
| Homes | A stream of the homes and the permission status. It gives a new value when HomeKit reports a change. |
| Values | Read a characteristic, and watch a set of them. Two watchers of one characteristic share one HomeKit notification, which stops when the last one ends. |
| Writes | Write a characteristic. It throws when HomeKit refuses. Comfort Zone adds this part with its first use. |

- HomeKit does not exist in the macOS SDK that the host tests use. The live client is behind `#if canImport(HomeKit)`, and everything else compiles and runs on the host.
- The process has one home manager. The first HomeKit applet that opens creates it. Launching Orchard does not, so launching never shows the permission question.
- The rules for modules in `AGENTS.md`, the `orchard-architecture` skill and `Scripts/check-deps.sh` get the new module. These paths are protected, so Brian approves that PR.

**App target.** The HomeKit entitlement, `NSHomeKitUsageDescription`, and the Mac sandbox entitlement for Home data. The text of the permission question covers both applets: "Orchard shows and controls the accessories in your home."

## Screens and flow

### Design source

The current screens of the HomeKit Browser app are the design. Brian decided this on 2026-12-27 as an exception to the wireframe rule. Screen tickets start in Ready, with no Design stage. Colours, type and spacing come from `DesignSystem`.

### Browser

A split view: the tree on the left, the details on the right. On an iPhone, the details open over the tree.

- **Tree.** A home has its rooms and its zones. A room has accessories, an accessory has services, and a service has characteristics. A zone has its rooms. Each level is in name order. A characteristic shows its live value.
- **Search.** Matches names in the whole tree. Each result shows its path.
- **Details.** Name, type and unique id, then the fields of that kind of node. Ids and values can be selected and copied. A characteristic also shows its metadata and its permissions.
- **Home menu.** Chooses the home when there is more than one. The first choice is the last used home, then the primary home.
- **Snapshot menu.** Export Snapshot and Open Snapshot. An open snapshot uses the same tree and details, with a banner that shows the file name and a "Return to Live" button.

### Other states

- Loading, before HomeKit gives its first answer.
- No permission, with a button to the system settings.
- No homes.
- A snapshot file that does not open, with the reason. The view on screen stays.

## Data and data safety

| Table or store | Fields | Notes |
| --- | --- | --- |
| `selection.v1` (key-value) | The id of the last used home | HomeKit ids are different on each device, so this never syncs |

- No database. HomeKit owns the data.
- What is soft-deleted: nothing.
- What must survive an app update: the last used home. Without it, the primary home opens.
- Anything sensitive: a snapshot has the names of the home, its rooms and its current user. It leaves the app only when the user exports it, to a place that the user picks. Logs never have these names.
- The snapshot format stays the same, so files from the old app open.

## Deep links

| Link | Opens or does |
| --- | --- |
| `orchard://homekitbrowser` | The browser, on the last used home |

There are no links to a node, because HomeKit ids are different on each device.

## Notifications and background work

None.

## Acceptance criteria

- [ ] The tile opens my home as a tree, on iPhone, iPad and Mac.
- [ ] When I turn a light on in the Home app, its value changes on the screen without a refresh.
- [ ] Search finds a characteristic by name and shows where it is.
- [ ] A snapshot that I export opens again and shows the same tree. A snapshot from the old app opens too.
- [ ] When I refuse the permission, the screen says how to change it.
- [ ] Launching Orchard does not ask for the Home permission. Opening the applet does.
- [ ] Nothing in the applet changes my home.
- [ ] The host tests cover the tree, search, details and snapshots, with an invented home.

## Assumptions

- The id is `homekitbrowser` and the name on the tile is "HomeKit Browser". The id is permanent.
- The shared code is its own module, not a part of `Platform`.
- Each applet remembers its own last used home. The old app shared one choice between its tabs.
- This applet does not wait for iCloud sync (spec 0001), because it has nothing to sync. Both can be built at the same time.
- Brian adds the HomeKit capability to the app id in the developer portal, if Xcode does not do it.
- The old app stays installed until Brian removes it.

## Open questions

None.
