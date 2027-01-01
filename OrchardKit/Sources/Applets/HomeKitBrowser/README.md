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
  | The browser | A home is chosen | The chosen home's name as the title, and the counts of its rooms, zones and accessories. Later tickets of epic #237 add the tree, the details, search and snapshots. |

- **The chosen home.** The home on screen stays while HomeKit has it. Otherwise the applet opens the last used home from `selection.v1`, then the primary home, then the first home. Each change of the chosen home saves `selection.v1`.
- **The home menu** is at the leading end of the toolbar, with the chosen home's name and `house`. It lists the homes in HomeKit's order, and choosing one shows it.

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

The applet has no database and no files. Its key-value store keeps one value:

| Key | Value | Syncs |
| --- | --- | --- |
| `selection.v1` | `HomeSelection`, the last chosen home, as `{"homeID": "<UUID>"}` | No |

A value that does not decode moves aside in the store, and the primary home opens.
