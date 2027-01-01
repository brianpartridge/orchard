---
name: orchard-architecture
description: Orchard's workspace and package layout, module dependency rules, the applet contract, platform rules for iPhone, iPad and Mac Catalyst, and TCA 1 conventions. Load before writing, moving or reviewing Swift code in Orchard, or when deciding where new code belongs.
---

# Orchard architecture

## Layout

`Orchard.xcworkspace` holds two things: `Orchard.xcodeproj`, a thin app target, and the local package `OrchardKit`, where all code lives. The package follows the pfw-spm skill: one target and one library product per module, a test target per module, and the app target depending on the products it needs. Use the pfw-spm skill for every `Package.swift` change.

| Target | May import | Holds |
| --- | --- | --- |
| `AppletKit` | Foundation, SwiftUI, Point-Free libraries | `Applet`, `AppletManifest`, `AppletID`, `DeepLink`, `AppletContext` |
| `Platform` | `AppletKit`, Point-Free libraries, system frameworks | Scoped `KeyValueStore`, `KeychainClient`, `AppletFileSystem`, `NotificationClient`, background tasks, quarantine, logging |
| `DesignSystem` | SwiftUI, UIKit | Colours, typography, tiles, empty states, shared controls, Mac touches (menu commands, keyboard shortcuts, hover) |
| `HomeKitClient` | Dependencies, DependenciesMacros, and HomeKit behind `#if canImport(HomeKit)`. No other module here | The homes as `Sendable` values, reads and watches of characteristics, and the one home manager of the process. No HomeKit class leaves it. |
| `<Name>Applet` | `AppletKit`, `Platform`, `DesignSystem`, Point-Free libraries; also `HomeKitClient`, when the applet's spec uses HomeKit | One applet |
| `AppletRegistry` | `AppletKit` and every `<Name>Applet` | The list of applets. Nothing else. |
| `Shell` | `AppletKit`, `Platform`, `DesignSystem`, `AppletRegistry` | Launcher, router, notification delegate, Settings and Data, diagnostics |

`Scripts/check-deps.sh` enforces the table. It names the applets that may use `HomeKitClient`: `HomeKitBrowserApplet` and `ComfortZoneApplet`. `Scripts/lint-sandbox.sh` refuses an import of HomeKit in any other module. An applet never imports `Shell`, `AppletRegistry` or another applet; when two applets need the same thing, it moves to `Platform` or `DesignSystem` through a planned ticket.

## The applet contract

`AppletKit` is the source of truth once it exists. Its shape:

- `AppletManifest`: `id` (lowercase, permanent), `displayName`, `symbol`, `tint`, `capabilities` (notification budget, background task names, `.cloudSync(container:)` when the spec turns sync on), `platforms` (`[.iPhone, .iPad, .mac]` by default).
- An entry point that builds the applet's root store and view. The shell calls it inside a dependency scope where every storage client, the notification client and the logger are already scoped to the applet's `id`. The shell prepares the scope on first open, never at app launch, and lets the applet add its own dependencies to it. An applet with a database opens it there. The shell knows nothing about databases, schemas, migrations or backups.
- A router that turns `orchard://<id>/...` into an action on the root store, or reports that it does not recognise the link.

The shell type-erases each applet's root view once, at the applet boundary. Nothing inside an applet uses `AnyView`.

## Where code goes

| You are adding | Put it in |
| --- | --- |
| A screen in an applet | `Applets/<Name>/<Screen>/<Screen>Feature.swift` and `<Screen>View.swift` |
| A dependency client only one applet uses | `Applets/<Name>/Clients/` |
| A client or view two applets need | `Platform` or `DesignSystem`, in its own ticket |
| Routes | `Applets/<Name>/Routes.swift` |
| Database tables and migrations | `Applets/<Name>/Persistence/` |
| Launcher or settings behaviour | `Shell` |

## Platforms

Orchard is one target for iPhone, iPad and Mac Catalyst ("Optimize Interface for Mac", same bundle ID). Applets are written once.

- Reducers and clients never import UIKit or AppKit and never check the platform. They already build for macOS so host tests run without a simulator; that keeps them platform-neutral.
- Views are SwiftUI only and adapt to available width and size class, not to the device. Mac touches come from `DesignSystem` modifiers.
- `#if targetEnvironment(macCatalyst)`, `os(...)` checks and UIKit or AppKit imports are allowed only in `DesignSystem`, `Platform` and `Shell`; lint enforces it.
- An applet that needs something the Mac lacks leaves `.mac` out of `platforms`, and the launcher hides it there.
- `make build` and `make build-mac` compile the app for iOS and Mac Catalyst; CI runs both on every PR. Nothing launches the app in a test.

## TCA 1 conventions

Follow the pfw ComposableArchitecture skill for APIs and for the build settings it recommends with TCA 1.x. On top of that:

- One `@Reducer` per screen, with `@ObservableState` state. Views send only view actions (`@ViewAction(for:)`); children talk to parents through `delegate` actions.
- Presentation with `@Presents` and `.ifLet`; stacks with `StackState` and `.forEach`.
- Effects are `.run` closures with structured concurrency and a `CancelID` enum when they can be cancelled or restarted. No Combine.
- Every outside-world value is a `@Dependency`: clocks, `date`, `uuid`, `calendar`, `timeZone`, `locale`, storage, notifications. Clients use `@DependencyClient` with live and test values.
- No SwiftUI previews: no `#Preview`, `PreviewProvider` or `previewValue`. Nobody opens them, and lint rejects them.
- Views hold no logic. If a view computes something, it belongs in state or a reducer.
- The package enables TCA's `ComposableArchitecture2Deprecations` trait, so new code avoids APIs that 2.0 removes. Do not silence those warnings.

## Naming

- `<Screen>Feature`, `<Screen>View`, `<Thing>Client`. Applet ids are lowercase words (`counter`, `quotes`).
- Test names say the behaviour: `incrementRaisesCount()`, not `testIncrement()`.
- Use the spec's vocabulary in types, actions and copy.
