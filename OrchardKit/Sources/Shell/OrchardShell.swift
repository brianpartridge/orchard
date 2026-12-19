import AppletKit
import ComposableArchitecture
@_spi(AppletHost) import Platform
import SwiftUI

/// Everything the app target needs: it makes one shell and shows its root view.
///
/// The app makes it before launch finishes, so work that iOS requires at that
/// time belongs in `init`.
@MainActor
public struct OrchardShell {
  private let store: StoreOf<AppFeature>
  private let host: AppletHost

  public init() {
    // The host is read here, outside the store's overrides, so its applets
    // never start from the shell's suite.
    @Dependency(\.appletHost) var host
    @Dependency(\.shellNotifications) var notifications
    self.host = host
    // Before launch ends, or the system gives a cold-start tap to nobody.
    // Nothing here asks for permission: only an applet does.
    notifications.becomeDelegate()
    let platform = AppletPlatform.current
    store = Store(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.currentPlatform = platform
      $0.scopeToShell()
    }
    store.send(.launched)
  }

  public var rootView: some View {
    AppView(store: store, host: host)
  }
}
