---
name: deep-links
description: Designing, implementing and testing orchard:// deep links for an applet with swift-url-routing, including the rule that links never destroy data. Load when adding or changing routes, or when a notification needs to open a screen.
---

# Deep links

## Grammar

`orchard://<applet-id>/<path>?<query>`

- `orchard://` opens the launcher. `orchard://<id>` opens the applet's root.
- Paths are lowercase nouns and verbs: `orchard://counter/<uuid>/increment`, `orchard://quotes/day/2026-12-11`.
- Query items carry optional input: `orchard://counter/new?title=Coffee`.
- Ids in paths are the row's UUID, never a position or a title.

## Implementation

1. Each applet has a `Route` enum in `Routes.swift` and a parser-printer built with swift-url-routing, so the same definition parses incoming URLs and prints URLs for notifications and sharing.
2. The shell parses the host into an `AppletID` and gives the rest to the applet's router.
3. The router turns a `Route` into an action on the applet's root store. Navigation happens in reducers, never in views.
4. An unrecognised link or an unknown id opens the applet's root (or the launcher) and shows the "Link not recognised" banner. Never crash, never guess.
5. Notifications store their link in `userInfo["orchard.link"]`, printed from a `Route`.

## Links never destroy data

A link may open, navigate, create, or apply a small, reversible change such as incrementing a counter. A link may never delete, reset, overwrite or bulk-change data; those actions always go through an in-app confirmation.

## Tests

- Round-trip every route: `parse(print(route)) == route`, with fixed UUIDs and dates.
- Malformed input: an unknown path, a bad UUID and a missing value each map to "not recognised".
- A `TestStore` test per route proves the right screen opens or the right action runs.
- List every route in the applet's `README.md`.
