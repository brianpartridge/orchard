import ComposableArchitecture
import SwiftUI

/// Everything the app target needs: it makes one shell and shows its root view.
///
/// The app makes it before launch finishes, so work that iOS requires at that
/// time belongs in `init`.
@MainActor
public struct OrchardShell {
  private let store: StoreOf<AppFeature>

  public init() {
    store = Store(initialState: AppFeature.State()) {
      AppFeature()
    }
  }

  public var rootView: some View {
    AppView(store: store)
  }
}
