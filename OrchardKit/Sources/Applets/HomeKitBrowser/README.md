# HomeKit Browser

Shows what HomeKit knows about a home as a tree: each room, zone, accessory, service and characteristic, with live values. The spec is [`0002-homekit-browser.md`](../../../../docs/specs/0002-homekit-browser.md), and the plan is [`0002-homekit-browser.md`](../../../../docs/plans/0002-homekit-browser.md).

The applet only reads. It never changes the home: it has no call that writes to HomeKit.

## Screens

- **The root** (`Root/`). It shows Loading, a `ProgressView` with "Loading…". Nothing asks HomeKit yet: later tickets of epic #237 follow the homes and add the tree, the details, search and snapshots.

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

None yet. The applet has no database, no settings and no files.
