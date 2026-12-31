import ComposableArchitecture
import SwiftUI

public struct RootView: View {
  let store: StoreOf<RootFeature>

  public var body: some View {
    switch store.content {
    case .loading:
      ProgressView {
        Text(
          "Loading…",
          bundle: .module,
          comment: "HomeKit Browser: shown while HomeKit has not given the homes yet."
        )
      }
    }
  }
}
