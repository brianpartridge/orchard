import SwiftUI

/// The first screen. It has no applets to show yet.
struct LauncherView: View {
  var body: some View {
    NavigationStack {
      ContentUnavailableView {
        Label {
          Text("No applets yet", bundle: .module)
        } icon: {
          Image(systemName: "tree")
        }
      }
      .accessibilityIdentifier("launcher")
      .navigationTitle(Text("Orchard", bundle: .module))
    }
  }
}

#Preview {
  LauncherView()
}
