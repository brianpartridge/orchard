---
name: new-applet
description: Step-by-step checklist for adding a new applet module to Orchard (package target, manifest, registry, routes, persistence, tests, docs). Load when a ticket creates an applet or its skeleton.
---

# Adding an applet

The first ticket of every new applet is its skeleton: an applet that appears in the launcher, opens an empty root screen, answers its root deep link, and is fully tested. Features come in later tickets.

## Checklist

1. **Confirm the id.** The spec fixes the applet id. It is permanent: it names the data sandbox, the URL host and every notification identifier.
2. **Create the module** at `OrchardKit/Sources/Applets/<Name>/`:
   - `<Name>Applet.swift`: the manifest and entry point
   - `Routes.swift`: the route enum and its parser-printer
   - `Root/RootFeature.swift` and `Root/RootView.swift`
   - `README.md`: purpose, routes, data kept, capabilities, notification budget, platforms, whether it syncs
3. **Add the targets** with the pfw-spm skill: a `<Name>Applet` library target with its product, and a `<Name>AppletTests` test target. Depend only on `AppletKit`, `Platform`, `DesignSystem` and Point-Free products, and on `HomeKitClient` when the spec uses HomeKit. `Scripts/check-deps.sh` names the applets that may use it. Copy the build settings an existing applet uses; do not invent new ones.
4. **Register it:** one line at the end of `AppletRegistry.all`, plus the product in the registry target's dependencies. The list is the order of the launcher, so never put an applet between two others.
5. **Declare capabilities and platforms.** A notification budget must keep the total across all applets at or under 64; the registry test checks this. Background task identifiers (`net.brianpartridge.orchard.<id>.<task>`) go in the manifest and in `App/Info.plist` under `BGTaskSchedulerPermittedIdentifiers`. Notification categories are named `<id>.<name>`. `platforms` stays at all three unless the spec says the Mac lacks something the applet needs. `.cloudSync` only if the spec turns sync on.
6. **Persistence, if the applet stores data:** follow `applet-persistence`. A CloudKit-ready schema v1 migration (UUID keys, no `UNIQUE`, defaults on `NOT NULL`), the schema tests, version 1 as SQL text in `Tests/<Name>AppletTests/ShippedSchemas/<Name>V1.swift`, and a migration test.
7. **Routes:** at least the root route, with a round-trip test (see `deep-links`).
8. **Tests:** `TestStore` tests for the root feature, a registry test that the applet appears with the right manifest.
9. **Docs:** the applet's `README.md`, and a row in `docs/applets.md`.
10. `make verify`, then open the PR as `pr-workflow` describes.

## Done looks like

- The tile shows in the launcher with the right name, symbol and tint, on iOS and in the Mac Catalyst app.
- `orchard://<id>` opens the applet.
- No file outside the applet folder changed except `Package.swift`, the registry, `Info.plist` (if it declares background tasks) and `docs/applets.md`.
