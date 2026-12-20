import AppletKit
import ComposableArchitecture
import Foundation
import SwiftUI
import URLRouting

/// Quote of the Day: one quote each day, with a morning notification and a
/// history of past quotes.
public enum QuotesApplet: Applet {
  public static let manifest = AppletManifest(
    id: "quotes",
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

  public static func makeSession() -> AppletSession<RootView> {
    let store = Store(initialState: RootFeature.State()) {
      RootFeature()
    }
    return AppletSession(rootView: RootView(store: store)) { link in
      guard let route = try? QuotesRoute.router.parse(link) else { return false }
      store.send(.open(route))
      return true
    }
  }
}
