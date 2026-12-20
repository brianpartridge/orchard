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
    tint: .orange
  )

  public static func makeSession() -> AppletSession<RootView> {
    let store = Store(initialState: RootFeature.State()) {
      RootFeature()
    }
    return AppletSession(rootView: RootView(store: store)) { link in
      guard let route = try? CounterRoute.router.parse(link) else { return false }
      store.send(.open(route))
      return true
    }
  }
}
