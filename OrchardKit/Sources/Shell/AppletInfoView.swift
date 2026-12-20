import AppletKit
import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: AppletInfoFeature.self)
struct AppletInfoView: View {
  @Bindable var store: StoreOf<AppletInfoFeature>

  var body: some View {
    NavigationStack {
      List {
        Section {
          Label {
            Text(store.tile.displayName)
          } icon: {
            Image(systemName: store.tile.symbol)
              .foregroundStyle(store.tile.tint)
          }
          LabeledContent {
            if let version = store.version {
              Text(verbatim: version)
            }
          } label: {
            Text("Orchard Version", bundle: .module, comment: "Applet info: the label of Orchard's version.")
          }
        }
        AppletDataSection(store: store.scope(\.data, action: \.data), id: store.tile.id)
      }
      .groupedListStyle()
      .navigationTitle(Text("Info", bundle: .module, comment: "The sheet with an applet's info and data."))
      .inlineTitle()
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button {
            send(.doneButtonTapped)
          } label: {
            Text("Done", bundle: .module, comment: "The button that closes Settings or an applet's info.")
          }
        }
      }
    }
    .alert($store.scope(\.data.alert, action: \.data.alert))
    .task { await send(.task).finish() }
  }
}

/// The size of one applet's data, with the actions of Settings, Data.
@ViewAction(for: DataFeature.self)
private struct AppletDataSection: View {
  let store: StoreOf<DataFeature>
  let id: AppletID

  var body: some View {
    let row = store.rows[id: id]
    Section {
      LabeledContent {
        if let row {
          SizeText(size: row.size)
        } else {
          ProgressView()
        }
      } label: {
        Text(
          "Data Size",
          bundle: .module,
          comment: "Applet info: the label of the size of the applet's data."
        )
      }
      if let row {
        export(row)
        moveAside(row)
      }
    } footer: {
      Text(
        "Export makes one zip of every file that the applet keeps. It changes nothing. Move Data Aside puts all of its data in the quarantine in Settings, Data, and the applet starts empty.",
        bundle: .module,
        comment: "Applet info: the footer below Export and Move Data Aside."
      )
    }
  }

  @ViewBuilder private func export(_ row: DataRow) -> some View {
    if case .ready(let archive) = row.export {
      ShareButton(archive: archive)
    }
    if row.export == .exporting {
      ExportingProgress()
    } else {
      Button {
        send(.exportTapped(id))
      } label: {
        Label {
          Text("Export", bundle: .module, comment: "Data screen: makes a zip of the applet's data.")
        } icon: {
          Image(systemName: "doc.zipper")
        }
      }
      .disabled(!row.canExport)
      .pointerHover()
    }
  }

  @ViewBuilder private func moveAside(_ row: DataRow) -> some View {
    if row.isMovingAside {
      ProgressView()
        .accessibilityLabel(
          Text("Moving aside", bundle: .module, comment: "Data screen: the data is moving to the quarantine.")
        )
    } else {
      Button(role: .destructive) {
        send(.moveAsideTapped(id))
      } label: {
        Label {
          Text(
            "Move Data Aside…",
            bundle: .module,
            comment: "Data screen: asks, then moves all of the applet's data to the quarantine."
          )
        } icon: {
          Image(systemName: "archivebox")
        }
      }
      .disabled(!row.canMoveAside)
      .pointerHover()
    }
  }
}
