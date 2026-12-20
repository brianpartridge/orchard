import ComposableArchitecture
import DesignSystem
import SwiftUI

public struct RootView: View {
  let store: StoreOf<RootFeature>

  public var body: some View {
    NavigationStack {
      EmptyState(
        Text("No counters yet", bundle: .module, comment: "Counter: the list when it has no counters."),
        systemImage: "plus.forwardslash.minus"
      )
      .navigationTitle(
        Text(
          "Counter",
          bundle: .module,
          comment: "The name of the Counter applet, on its tile, and the title of the list of counters."
        )
      )
    }
  }
}
