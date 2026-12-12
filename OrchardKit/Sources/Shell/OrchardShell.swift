import SwiftUI

/// Everything the app target needs: it makes one shell and shows its root view.
///
/// The app makes it before launch finishes, so work that iOS requires at that
/// time belongs in `init`.
@MainActor
public struct OrchardShell {
  public init() {}

  public var rootView: some View {
    LauncherView()
  }
}
