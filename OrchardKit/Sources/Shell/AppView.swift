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
      .unrecognizedLinkBanner(isPresented: store.isShowingUnrecognizedLink)
      .fullScreen(item: $store.openApplet.sending(\.view.openAppletChanged)) { applet in
        AppletScreen(root: host.view(for: applet.id)) {
          send(.closeButtonTapped)
        }
        // Again inside the presentation, which covers the launcher.
        .unrecognizedLinkBanner(isPresented: store.isShowingUnrecognizedLink)
      }
      .onOpenURL { url in
        send(.openURL(url))
      }
      .task { await send(.task).finish() }
  }
}

extension View {
  /// The "Link not recognised" banner. It never takes a tap.
  fileprivate func unrecognizedLinkBanner(isPresented: Bool) -> some View {
    banner(
      isPresented: isPresented,
      message: Text(
        "Link not recognised",
        bundle: .module,
        comment: "Banner when Orchard cannot follow an orchard:// link, or cannot find what it names."
      )
    )
  }
}

/// An open applet, with the shell's close button above it.
private struct AppletScreen: View {
  let root: AnyView?
  let close: () -> Void

  var body: some View {
    root
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      // An inset, so the button never covers the applet's own navigation bar.
      .safeAreaInset(edge: .top, alignment: .leading, spacing: 0) {
        closeButton
      }
  }

  private var closeButton: some View {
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
    // Escape, the key that dismisses what is presented. Not ⌘W: on Mac
    // Catalyst the system's Close menu item uses it for the window.
    .keyboardShortcut(.cancelAction)
    .padding(.horizontal, Spacing.medium)
    .padding(.vertical, Spacing.small)
  }
}
