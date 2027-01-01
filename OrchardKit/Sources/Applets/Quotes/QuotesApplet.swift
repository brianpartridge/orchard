import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import SwiftUI
import URLRouting
import os

/// Quote of the Day: one quote each day, with a morning notification and a
/// history of past quotes.
public enum QuotesApplet: Applet {
  /// Quotes' id, also for code that does not run on the main actor, such as
  /// the links of its notifications.
  nonisolated static let id: AppletID = "quotes"

  public static let manifest = AppletManifest(
    id: id,
    displayName: LocalizedStringResource(
      "Quotes",
      bundle: .atURL(Bundle.module.bundleURL),
      comment: "The name of the Quotes applet, on its tile."
    ),
    symbol: "quote.opening",
    tint: .indigo,
    capabilities: [
      // The rolling window of the next 14 daily quotes.
      .localNotifications(budget: 14),
      // Keeps the window full while Orchard is not open.
      .backgroundRefresh(task: refreshTask),
      // Only the favorites. Days, shuffle, settings and notifications stay on the device.
      .cloudSync(container: cloudContainer),
    ],
    cloudCopyNote: LocalizedStringResource(
      "Your favorites come back from iCloud. The history of past days does not come back.",
      bundle: .atURL(Bundle.module.bundleURL),
      comment:
        "Quotes: the end of the confirmation in Settings, Data before Quotes' data moves aside. It says what comes back."
    )
  )

  /// The CloudKit container that Quotes syncs its favorites with.
  nonisolated static let cloudContainer = "iCloud.net.brianpartridge.orchard.quotes"

  /// Opens Quotes' database and runs its migrations, writes the day's
  /// backup, then starts sync, once for each process. The background refresh
  /// opens Quotes too, so it starts sync as well.
  public static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.openQuotesDatabase()
    dependencies.writeQuotesAutomaticBackup()
    dependencies.startQuotesSync()
  }

  /// Stops the sync engine, which ends the work that watches it.
  public static func scopeWillEnd() {
    @Dependency(\.quotesSync) var quotesSync
    quotesSync.stop()
  }

  /// The root's first state, with what `prepareDependencies(_:)` found.
  static func initialState() -> RootFeature.State {
    @Dependency(\.quotesDatabaseStatus) var databaseStatus
    return RootFeature.State(databaseStatus: databaseStatus)
  }

  /// The background refresh tops up the window, so the notifications go on
  /// while Orchard is not open. It needs no session, and it changes only
  /// Quotes' own notifications, rows and shuffle.
  public static func refresh(task: String) async throws {
    guard task == refreshTask else {
      @Dependency(\.appletLogger) var logger
      logger.error("Quotes has no background task \(task, privacy: .public)")
      return
    }
    try await DeliveryScheduler.fillWindow()
  }

  /// The name of the background task in the manifest.
  static let refreshTask = "refresh"

  public static func makeSession() -> AppletSession<RootView> {
    let store = Store(initialState: initialState()) {
      RootFeature()
    }
    return AppletSession(rootView: RootView(store: store)) { link in
      guard let route = try? QuotesRoute.router.parse(link) else { return false }
      store.send(.open(route))
      return true
    }
  }
}
