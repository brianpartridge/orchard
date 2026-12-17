import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: AppFeature.self)
struct AppView: View {
  @Bindable var store: StoreOf<AppFeature>
  /// Keeps the root view of the open applet. The store's own host.
  let host: AppletHost

  var body: some View {
    LauncherView(store: store.scope(\.launcher, action: \.launcher))
      .fullScreen(item: $store.openApplet.sending(\.view.openAppletChanged)) { applet in
        AppletScreen(root: host.view(for: applet.id)) {
          send(.closeButtonTapped)
        }
      }
  }
}

/// An open applet, with the shell's close button over it.
private struct AppletScreen: View {
  let root: AnyView?
  let close: () -> Void

  var body: some View {
    ZStack(alignment: .topLeading) {
      root
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      Button(action: close) {
        Label {
          Text("Close", bundle: .module, comment: "The button that closes an applet and shows the launcher.")
        } icon: {
          Image(systemName: "xmark")
        }
        .labelStyle(.iconOnly)
        .font(.body.weight(.semibold))
        .padding(Spacing.small)
        .background(.regularMaterial, in: .circle)
        .contentShape(.circle)
      }
      .buttonStyle(.plain)
      .pointerHover()
      // ⌘W, the Mac's shortcut for closing what is in front.
      .keyboardShortcut("w", modifiers: .command)
      .padding(Spacing.medium)
    }
  }
}
