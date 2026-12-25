import AppletKit
import ComposableArchitecture
import Foundation
import SwiftUI
import URLRouting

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
      .backgroundRefresh(task: "refresh"),
    ]
  )

  /// Opens Quotes' database and runs its migrations, once for each process.
  public static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.openQuotesDatabase()
  }

  /// The root's first state, with what `prepareDependencies(_:)` found.
  static func initialState() -> RootFeature.State {
    @Dependency(\.quotesDatabaseStatus) var databaseStatus
    return RootFeature.State(databaseStatus: databaseStatus)
  }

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
