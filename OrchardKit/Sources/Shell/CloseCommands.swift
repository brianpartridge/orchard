import ComposableArchitecture
import SwiftUI

#if os(iOS)
  import UIKit
#endif

/// The File menu's close items, in place of the system's Close.
///
/// While an applet is open, "Close Counter" has ⌘W and "Close Window" has
/// ⇧⌘W. On the launcher, "Close Window" has ⌘W, as the system's Close had.
/// "Close Window" shows only where the app has more than one scene: never on
/// an iPhone, where closing the only scene would close the app.
struct CloseCommands: Commands {
  let store: StoreOf<AppFeature>
  let host: AppletHost

  var body: some Commands {
    // The system's Close is in this group.
    CommandGroup(replacing: .saveItem) {
      CloseMenuItems(store: store, host: host)
    }
  }

  /// "Close Counter", for every control that closes the open applet: the File
  /// menu item, the Mac's title bar button, Esc and the VoiceOver action.
  static func title(for name: String) -> String {
    String(
      localized: "Close \(name)",
      bundle: .module,
      comment:
        "The File menu item, the Mac's title bar button, the Esc key and the VoiceOver action that close the open applet. The argument is the applet's name."
    )
  }
}

@ViewAction(for: AppFeature.self)
private struct CloseMenuItems: View {
  let store: StoreOf<AppFeature>
  let host: AppletHost

  var body: some View {
    if let applet = store.openApplet {
      Button {
        send(.closeCommand)
      } label: {
        Text(verbatim: CloseCommands.title(for: host.displayName(for: applet.id)))
      }
      .keyboardShortcut("w", modifiers: .command)
    }
    if canCloseWindow {
      Button {
        closeWindow()
      } label: {
        Text("Close Window", bundle: .module, comment: "The File menu item that closes Orchard's window.")
      }
      .keyboardShortcut("w", modifiers: store.openApplet == nil ? .command : [.command, .shift])
    }
  }

  /// Whether a window can close without closing the app, as on the Mac and on
  /// an iPad. An iPhone has one scene, so it has no "Close Window", as before.
  private var canCloseWindow: Bool {
    #if os(iOS)
      UIApplication.shared.supportsMultipleScenes
    #else
      false
    #endif
  }

  /// Closes the window that has the keyboard, as the system's Close does.
  private func closeWindow() {
    #if os(iOS)
      let scene = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
      if let scene {
        UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
      }
    #endif
  }
}
