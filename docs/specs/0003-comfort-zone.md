# Spec 0003: Comfort Zone

- **Idea:** none. Brian asked for this on 2026-12-27.
- **Applet:** new: `comfortzone`
- **Visual score:** 5. The screens exist already in the HomeKit Browser app. See *Design source*.
- **Platforms:** iPhone, iPad, Mac
- **iCloud sync:** yes. Presets and favourite zones.

## Problem

Brian controls his home by zone, such as a floor, and not by accessory. He wants to see the state of each zone at a glance, and to set the climate or the lights of a whole zone in one step. The Dashboard tab of the HomeKit Browser app does this today. It moves into Orchard as its own applet.

## Scope

- A dashboard of the zones of a home, with climate, lights, valves and locks.
- Set the climate or the lights of a whole zone.
- Save the settings as a preset, and apply a preset to any zone that it fits.
- Favourite zones, which come first.
- Presets and favourites sync through iCloud.

## Non-goals

- Shortcuts, Siri and App Intents. They come later. Brian keeps the old app for his present automations.
- Control of valves and locks. The applet only shows them.
- Changes to zones, rooms or accessories. The Home app does that.
- Schedules and automations.
- An import of the presets and favourites from the old app. Orchard cannot read another app's iCloud storage.

## What must exist first

- **Spec 0001, iCloud sync.** It gives the entitlements, `.cloudSync`, and the account and backup rules. Comfort Zone syncs from its first release.
- **Spec 0002, HomeKit Browser.** It gives the `HomeKitClient` module and the HomeKit entitlement. Its section *The source code* applies here too: the repo, the commit, and the rule that no data from a real home goes into Orchard.

## Screens and flow

### Design source

The current Dashboard screens of the HomeKit Browser app are the design. Brian decided this on 2026-12-27 as an exception to the wireframe rule. Screen tickets start in Ready, with no Design stage. Colours, type and spacing come from `DesignSystem`.

### Dashboard

A list of zones: favourites first, then by name. It leaves out a zone with nothing to show. Each zone has its name, a presets menu, a star, and one card for each kind of accessory that it has. A collapsed zone shows small icons. An expanded zone shows the full cards.

| Card | Shows |
| --- | --- |
| Climate | The average temperature, the target, the mode, and what is on. A warning when one unit heats while another cools. |
| Lights | How many are on, and which |
| Valves | How many are open, and which |
| Locks | How many are unlocked, and which. A warning for a jammed lock. |

A tap on a card opens a sheet with every accessory of that kind. The sheets for climate and lights have a Configure button. A home menu chooses the home, and a Refresh button reads every value on screen again, because HomeKit sometimes misses a change.

### Climate

The user picks one configuration and its settings, sees which accessories it changes, and applies it.

| Configuration | Radiators | Heat pumps | Fans alone |
| --- | --- | --- | --- |
| All Off | Off | Off, fan off | Off |
| Fans Only | Off | Fan only | On |
| Cool | Off | Cool | No change |
| Heat (Oil) | Heat | Off, fan off | Off |
| Heat (Electric) | Off | Heat | No change |
| Heat (Both) | Heat, with its own target | Heat | No change |

- A configuration that does not fit the zone's accessories is off.
- The settings are the target temperature, the fan speed and oscillation, each only where it applies. Temperatures use the unit of the device.
- The defaults are those of the old app: 72°F or 22°C for Cool, automatic fan where it exists and low where it does not, and oscillation on where the zone has it.

**Rules that came from real devices.** Keep each one, with a test:

- To turn a thermostat off, write only its mode. A write of the target temperature can start some units again.
- When a heat pump has a separate "fan mode" switch, Fans Only turns that switch on and does not write to the thermostat.
- All Off never writes to the "fan mode" switch. That write can start the unit again.
- To turn a fan on, set its manual or automatic mode before its power and speed.
- Writes in one room run one after another. Rooms run at the same time.
- A thermostat, a fan and a switch in one room can be one heat pump. The rules that match them by name move over unchanged.

### Lights

Off, On, or Dim with a brightness from 1 to 100 percent. On sets full brightness. Dim turns on a light that cannot dim.

### Presets

- **Save as Preset**, in the climate sheet and the lights sheet, asks for a name.
- The presets menu of a zone lists the presets that fit it. A tap applies one.
- **Manage Presets** lists all presets with Rename and Delete. **Recently Deleted** restores a preset.

### Failures

The old app hides a write that fails. Comfort Zone does not. When an accessory does not answer, the others still change, and a message names those that failed. The loading, no permission and no homes states are the same as in spec 0002.

## Data and data safety

| Table or store | Fields | Notes |
| --- | --- | --- |
| `presets` | `id`, `name`, `climateMode`, `primaryTemperature`, `secondaryTemperature`, `fanSpeed`, `oscillates`, `lightsMode`, `brightness`, `createdAt`, `updatedAt`, `deletedAt` | Syncs. The climate fields are empty for a lights preset, and the reverse. Temperatures are in °C. |
| `favoriteZones` | `id`, `homeName`, `zoneName`, `createdAt`, `updatedAt`, `deletedAt` | Syncs. By name, because HomeKit ids are different on each device. |
| `selection.v1`, `expandedZones.v1` (key-value) | The last used home, the expanded zones | HomeKit ids, so they stay on the device |

- What is soft-deleted, and how it is restored: a preset, from Recently Deleted. Removing a star sets `deletedAt`, and a new star clears it.
- Two devices can add the same favourite. A zone is a favourite when any of its rows is not deleted. Removing the star deletes all of them, softly.
- A value that this build does not know, such as a mode from a newer build, stays in the row. The preset shows as "Needs a newer version" and cannot be applied.
- What must survive an app update: every preset and favourite.
- Anything sensitive: the names of homes and zones. They go only to the user's private iCloud database, and never into logs.
- Tables follow CloudKit's rules: UUID primary keys, no `UNIQUE`, defaults on `NOT NULL`.
- **Container:** `iCloud.net.brianpartridge.orchard.comfortzone`. Brian creates it, and deploys the schema to Production before the PR that turns sync on merges.

## Deep links

| Link | Opens or does |
| --- | --- |
| `orchard://comfortzone` | The dashboard, on the last used home |
| `orchard://comfortzone/presets` | Manage Presets |

No link changes an accessory. Another app can open a link, and it must not be able to change the home.

## Notifications and background work

None.

## Acceptance criteria

- [ ] The dashboard shows each zone with its climate, lights, valves and locks, and the values change without a refresh.
- [ ] I can set the climate of a whole zone in one step, and each accessory gets the state in the climate table.
- [ ] After All Off, no heat pump starts again by itself.
- [ ] I can set all the lights of a zone to off, on or a brightness.
- [ ] A preset that I save on my iPhone is on my Mac after a sync, and I can apply it there.
- [ ] A favourite zone comes first on each device.
- [ ] A deleted preset comes back from Recently Deleted.
- [ ] When an accessory does not answer, a message names it, and the other accessories still change.
- [ ] No link changes my home.
- [ ] The host tests cover each row of the climate table and each rule from real devices, with an invented home.

## Assumptions

- The id is `comfortzone` and the name on the tile is "Comfort Zone". Brian said that the name works for now. The name can change later, but the id cannot.
- Presets do not belong to a zone, as in the old app.
- A renamed home or zone loses its star, as in the old app.
- Brian makes his presets again by hand.
- The Refresh button is in every build. The old app has it only in Debug builds.
- The message about failed accessories, Recently Deleted and "Needs a newer version" are new. Orchard's rules on errors and data ask for them.

## Open questions

None.
