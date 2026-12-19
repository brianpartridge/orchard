import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: DataFeature.self)
struct DataView: View {
  @Bindable var store: StoreOf<DataFeature>

  var body: some View {
    List {
      Section {
        ForEach(store.rows) { row in
          DataRowView(row: row) {
            send(.exportTapped(row.id))
          }
        }
      } footer: {
        Text(
          "Export makes one zip of every file that an applet keeps. It changes nothing.",
          bundle: .module,
          comment: "Footer of the Data screen in Settings."
        )
      }
    }
    .groupedListStyle()
    .navigationTitle(
      Text("Data", bundle: .module, comment: "The Settings page that lists each applet's data.")
    )
    .inlineTitle()
    .alert($store.scope(\.alert, action: \.alert))
    .task { await send(.task).finish() }
  }
}

private struct DataRowView: View {
  let row: DataRow
  let export: () -> Void

  var body: some View {
    HStack(spacing: Spacing.medium) {
      Label {
        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
          name
          details
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      } icon: {
        Image(systemName: row.symbol ?? "archivebox")
      }
      Spacer(minLength: Spacing.small)
      action
    }
  }

  @ViewBuilder private var name: some View {
    if let displayName = row.displayName {
      Text(displayName)
    } else {
      Text(verbatim: row.id.rawValue)
    }
  }

  @ViewBuilder private var details: some View {
    HStack(spacing: Spacing.xSmall) {
      if let byteCount = row.byteCount {
        Text(byteCount, format: .byteCount(style: .file))
      } else {
        Text("No data", bundle: .module, comment: "Data screen: the applet has never kept anything.")
      }
      if row.isRetired {
        Text("Retired", bundle: .module, comment: "Data screen: this build has no applet for this data.")
      } else if row.isHidden {
        Text("Hidden", bundle: .module, comment: "Data screen: the applet has no tile in the launcher.")
      }
    }
  }

  @ViewBuilder private var action: some View {
    switch row.export {
    case .none:
      if row.byteCount != nil {
        Button(action: export) {
          Text("Export", bundle: .module, comment: "Data screen: makes a zip of the applet's data.")
        }
        .buttonStyle(.borderless)
        .pointerHover()
      }
    case .exporting:
      ProgressView()
    case .ready(let archive):
      ShareLink(item: archive) {
        Label {
          Text("Share", bundle: .module, comment: "Data screen: shares the zip that Export made.")
        } icon: {
          Image(systemName: "square.and.arrow.up")
        }
      }
      .buttonStyle(.borderless)
      .pointerHover()
    }
  }
}
