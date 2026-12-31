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

None yet. The applet has no database, no settings and no files.
