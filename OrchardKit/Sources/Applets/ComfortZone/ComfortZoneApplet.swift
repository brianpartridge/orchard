import AppletKit
import ComposableArchitecture
import Foundation
import SwiftUI
import URLRouting

/// Comfort Zone: a dashboard of the zones of a home, where the climate or the
/// lights of a whole zone change in one step.
public enum ComfortZoneApplet: Applet {
  public static let manifest = AppletManifest(
    id: "comfortzone",
    displayName: LocalizedStringResource(
      "Comfort Zone",
      bundle: .atURL(Bundle.module.bundleURL),
      comment: "The name of the Comfort Zone applet, on its tile and as the title of its root screen."
    ),
    symbol: "sofa.fill",
    tint: .green,
    capabilities: [.cloudSync(container: cloudContainer)],
    cloudCopyNote: LocalizedStringResource(
      "Your presets and favorite zones come back from iCloud.",
      bundle: .atURL(Bundle.module.bundleURL),
      comment:
        "Comfort Zone: the end of the confirmation in Settings, Data before Comfort Zone's data moves aside. It says what comes back."
    )
  )

  /// The CloudKit container that Comfort Zone syncs its presets and favorite zones with.
  nonisolated static let cloudContainer = "iCloud.net.brianpartridge.orchard.comfortzone"

  /// Opens Comfort Zone's database and runs its migrations, writes the day's
  /// backup, then starts sync, once for each process. Version 1 has nothing
  /// to back up before it migrates.
  public static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.openComfortZoneDatabase()
    dependencies.writeComfortZoneAutomaticBackup()
    dependencies.startComfortZoneSync()
  }

  /// Stops the sync engine, which ends the work that watches it.
  public static func scopeWillEnd() {
    @Dependency(\.comfortZoneSync) var comfortZoneSync
    comfortZoneSync.stop()
  }

  /// The root's first state, with what `prepareDependencies(_:)` found.
  static func initialState() -> RootFeature.State {
    @Dependency(\.comfortZoneDatabaseStatus) var databaseStatus
    return RootFeature.State(databaseStatus: databaseStatus)
  }

  public static func makeSession() -> AppletSession<RootView> {
    let store = Store(initialState: initialState()) {
      RootFeature()
    }
    return AppletSession(rootView: RootView(store: store)) { link in
      guard let route = try? ComfortZoneRoute.router.parse(link) else { return false }
      store.send(.open(route))
      return true
    }
  }
}
