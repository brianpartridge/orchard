import AppletKit
import ComposableArchitecture
import Foundation
import SwiftUI
import URLRouting

/// HomeKit Browser: what HomeKit knows about a home, as a tree. It only reads,
/// and never changes the home.
public enum HomeKitBrowserApplet: Applet {
  public static let manifest = AppletManifest(
    id: "homekitbrowser",
    displayName: LocalizedStringResource(
      "HomeKit Browser",
      bundle: .atURL(Bundle.module.bundleURL),
      comment: "The name of the HomeKit Browser applet, on its tile."
    ),
    symbol: "homekit",
    tint: .teal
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
      guard let route = try? HomeKitBrowserRoute.router.parse(link) else { return false }
      store.send(.open(route))
      return true
    }
  }
}
