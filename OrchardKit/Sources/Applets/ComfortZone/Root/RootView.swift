import ComposableArchitecture
import SwiftUI

public struct RootView: View {
  let store: StoreOf<RootFeature>

  public var body: some View {
    content
      .task { await store.send(.view(.task)).finish() }
  }

  @ViewBuilder private var content: some View {
    switch store.content {
    case .loading:
      ProgressView {
        Text(
          "Loading…",
          bundle: .module,
          comment: "Comfort Zone: shown while HomeKit has not given the homes yet."
        )
      }
    }
  }
}
