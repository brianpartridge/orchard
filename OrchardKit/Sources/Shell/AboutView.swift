import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: AboutFeature.self)
struct AboutView: View {
  let store: StoreOf<AboutFeature>

  var body: some View {
    List {
      if let info = store.info {
        Section {
          LabeledContent {
            Text(verbatim: info.version)
          } label: {
            Text("Version", bundle: .module, comment: "About: the label of Orchard's version.")
          }
          LabeledContent {
            Text(verbatim: info.build)
          } label: {
            Text("Build", bundle: .module, comment: "About: the label of the build number.")
          }
          LabeledContent {
            Text(verbatim: info.shortSHA)
              .monospaced()
          } label: {
            Text("Commit", bundle: .module, comment: "About: the label of the git commit of the build.")
          }
        }
        Section {
          Button {
            send(.copyTapped)
          } label: {
            if store.didCopy {
              Label {
                Text("Copied", bundle: .module, comment: "About: the button after it copied the version.")
              } icon: {
                Image(systemName: "checkmark")
              }
            } else {
              Label {
                Text(
                  "Copy",
                  bundle: .module,
                  comment: "About: the button that copies the version, build and commit."
                )
              } icon: {
                Image(systemName: "doc.on.doc")
              }
            }
          }
        } footer: {
          Text(
            "Copy puts the version, the build and the commit on the pasteboard, for a bug report.",
            bundle: .module,
            comment: "About: the footer below the Copy button."
          )
        }
      }
    }
    .groupedListStyle()
    .navigationTitle(
      Text("About", bundle: .module, comment: "The Settings page with Orchard's version, build and commit.")
    )
    .inlineTitle()
    .task { await send(.task).finish() }
  }
}
