import AppletKit
import ComposableArchitecture
import Foundation
import SwiftUI
import URLRouting

/// Counter: a list of named counters.
public enum CounterApplet: Applet {
  public static let manifest = AppletManifest(
    id: "counter",
    displayName: LocalizedStringResource(
      "Counter",
      bundle: .atURL(Bundle.module.bundleURL),
      comment: "The name of the Counter applet, on its tile, and the title of the list of counters."
    ),
    symbol: "plus.forwardslash.minus",
    tint: .orange,
    capabilities: [.cloudSync(container: cloudContainer)],
    cloudCopyNote: LocalizedStringResource(
      "Your counters come back from iCloud.",
      bundle: .atURL(Bundle.module.bundleURL),
      comment:
        "Counter: the end of the confirmation in Settings, Data before Counter's data moves aside. It says what comes back."
    )
  )

  /// The CloudKit container that Counter syncs its counters with.
  nonisolated static let cloudContainer = "iCloud.net.brianpartridge.orchard.counter"

  /// Opens Counter's database and runs its migrations, writes the day's
  /// backup, then starts sync, once for each process.
  public static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.openCounterDatabase()
    dependencies.writeCounterAutomaticBackup()
    dependencies.startCounterSync()
  }

  /// Stops the sync engine, which ends the work that watches it.
  public static func scopeWillEnd() {
    @Dependency(\.counterSync) var counterSync
    counterSync.stop()
  }

  /// The root's first state, with what `prepareDependencies(_:)` found.
  static func initialState() -> RootFeature.State {
    @Dependency(\.counterDatabaseStatus) var databaseStatus
    return RootFeature.State(databaseStatus: databaseStatus)
  }

  public static func makeSession() -> AppletSession<RootView> {
    let store = Store(initialState: initialState()) {
      RootFeature()
    }
    return AppletSession(rootView: RootView(store: store)) { link in
      guard let route = try? CounterRoute.router.parse(link) else { return false }
      store.send(.open(route))
      return true
    }
  }
}
