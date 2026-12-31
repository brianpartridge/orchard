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
      comment: "The name of the Comfort Zone applet, on its tile."
    ),
    symbol: "sofa.fill",
    tint: .green
  )

  /// The root's first state.
  static func initialState() -> RootFeature.State {
    RootFeature.State()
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
