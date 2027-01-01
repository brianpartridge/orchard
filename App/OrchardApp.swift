import Shell
import SwiftUI

@main
struct OrchardApp: App {
  let shell = OrchardShell()

  var body: some Scene {
    WindowGroup {
      shell.rootView
    }
    .commands {
      shell.commands
    }
  }
}
