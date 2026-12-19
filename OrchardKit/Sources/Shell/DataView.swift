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
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    // At the accessibility text sizes, the action goes below the name.
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.small))
      : AnyLayout(HStackLayout(spacing: Spacing.medium))
    layout {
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
      if !dynamicTypeSize.isAccessibilitySize {
        Spacer(minLength: Spacing.small)
      }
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
      switch row.size {
      case .noData:
        Text("No data", bundle: .module, comment: "Data screen: the applet has never kept anything.")
      case .bytes(let byteCount):
        Text(byteCount, format: .byteCount(style: .file))
      case .unknown:
        Text("Size unknown", bundle: .module, comment: "Data screen: the applet's data could not be read.")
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
      if row.size != .noData {
        Button(action: export) {
          Text("Export", bundle: .module, comment: "Data screen: makes a zip of the applet's data.")
        }
        .buttonStyle(.borderless)
        .pointerHover()
      }
    case .exporting:
      ProgressView()
        .accessibilityLabel(
          Text("Exporting", bundle: .module, comment: "Data screen: the zip is being made.")
        )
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
