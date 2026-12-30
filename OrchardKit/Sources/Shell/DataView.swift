import AppletKit
import ComposableArchitecture
import DesignSystem
import Platform
import SwiftUI

@ViewAction(for: DataFeature.self)
struct DataView: View {
  @Bindable var store: StoreOf<DataFeature>

  var body: some View {
    List {
      if let iCloud = store.iCloud {
        ICloudSectionView(section: iCloud)
      }
      Section {
        ForEach(store.rows) { row in
          DataRowView(row: row) {
            send(.exportTapped(row.id))
          } moveAside: {
            send(.moveAsideTapped(row.id))
          }
        }
      } footer: {
        Text(
          "Export makes one zip of every file that an applet keeps. It changes nothing. Move Data Aside puts all of an applet's data in the quarantine, and the applet starts empty.",
          bundle: .module,
          comment: "Footer of the list of applets on the Data screen in Settings."
        )
      }
      Section {
        if store.quarantineIsUnreadable {
          Text(
            "The quarantine could not be read. Nothing in it was changed.",
            bundle: .module,
            comment: "Data screen: the list of the quarantine could not be read."
          )
          .foregroundStyle(.secondary)
        } else if store.entries.isEmpty {
          Text(
            "Nothing has been moved aside.",
            bundle: .module,
            comment: "Data screen: the quarantine has no entries."
          )
          .foregroundStyle(.secondary)
        }
        ForEach(store.entries) { row in
          QuarantineRowView(row: row) {
            send(.exportEntryTapped(row.id))
          }
        }
      } header: {
        Text(
          "Quarantine",
          bundle: .module,
          comment: "Data screen: the heading of the data that was moved aside."
        )
      } footer: {
        Text(
          "Orchard keeps all data that was moved aside. Export makes a zip of it.",
          bundle: .module,
          comment: "Footer of the quarantine on the Data screen in Settings."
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

/// The iCloud account, then each applet that syncs with its status.
private struct ICloudSectionView: View {
  let section: ICloudSection

  var body: some View {
    Section {
      LabeledContent {
        accountStatus
      } label: {
        Label {
          Text("Account", bundle: .module, comment: "Data screen: the iCloud account of this device.")
        } icon: {
          Image(systemName: "icloud")
        }
      }
      ForEach(section.rows) { row in
        SyncRowView(row: row)
      }
    } header: {
      Text(
        "iCloud",
        bundle: .module,
        comment: "Data screen: the heading of the iCloud account and sync status."
      )
    }
  }

  @ViewBuilder private var accountStatus: some View {
    switch section.account {
    case .available:
      Text("Available", bundle: .module, comment: "Data screen: an iCloud account is signed in.")
    case .signedOut:
      Text("Signed out", bundle: .module, comment: "Data screen: no iCloud account is signed in.")
    case .restricted:
      Text("Restricted", bundle: .module, comment: "Data screen: a device policy keeps iCloud from Orchard.")
    case .notKnown:
      Text("Not known", bundle: .module, comment: "Data screen: the iCloud account status cannot be read.")
    }
  }
}

/// One applet that syncs, with its status and, for a problem, what it means.
private struct SyncRowView: View {
  let row: SyncRow

  var body: some View {
    LabeledContent {
      VStack(alignment: .trailing, spacing: Spacing.xxSmall) {
        status
        if let detail {
          detail
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
      .multilineTextAlignment(.trailing)
    } label: {
      Label {
        Text(row.displayName)
      } icon: {
        Image(systemName: row.symbol)
      }
    }
  }

  @ViewBuilder private var status: some View {
    switch row.status {
    case .waitingForICloud:
      Text(
        "Waiting for iCloud",
        bundle: .module,
        comment: "Data screen: the applet syncs when iCloud is available."
      )
    case .syncing:
      Text("Syncing", bundle: .module, comment: "Data screen: the applet sends or fetches changes now.")
    case .notSyncedYet:
      Text("Not synced yet", bundle: .module, comment: "Data screen: the applet has not reported a sync yet.")
    case .upToDate:
      Text("Up to date", bundle: .module, comment: "Data screen: the applet's last sync ended with no error.")
    case .failed(.iCloudFull):
      Text("iCloud is full", bundle: .module, comment: "Data screen: the user's iCloud storage is full.")
    case .failed(.couldNotStart):
      Text("Sync could not start", bundle: .module, comment: "Data screen: the applet's sync did not start.")
    case .failed(.dataUnavailable):
      Text(
        "The data on this device could not open",
        bundle: .module,
        comment: "Data screen: the applet's data did not open, so nothing syncs."
      )
    case .failed(.couldNotSync):
      Text("Could not sync", bundle: .module, comment: "Data screen: the applet's last sync failed.")
    }
  }

  /// What a problem means, under its status.
  private var detail: Text? {
    switch row.status {
    case .failed(.couldNotStart):
      Text(
        "The data on this device is safe.",
        bundle: .module,
        comment: "Data screen: under Sync could not start."
      )
    case .failed(.couldNotSync):
      Text(
        "Orchard tries again the next time the applet opens.",
        bundle: .module,
        comment: "Data screen: under Could not sync."
      )
    default:
      nil
    }
  }
}

private struct DataRowView: View {
  let row: DataRow
  let export: () -> Void
  let moveAside: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    // At the accessibility text sizes, the actions go below the name.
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
      actions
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
      SizeText(size: row.size)
      if row.isRetired {
        Text("Retired", bundle: .module, comment: "Data screen: this build has no applet for this data.")
      } else if row.isHidden {
        Text("Hidden", bundle: .module, comment: "Data screen: the applet has no tile in the launcher.")
      }
    }
  }

  @ViewBuilder private var actions: some View {
    if row.isMovingAside {
      ProgressView()
        .accessibilityLabel(
          Text("Moving aside", bundle: .module, comment: "Data screen: the data is moving to the quarantine.")
        )
    } else if row.export == .exporting {
      ExportingProgress()
    } else {
      HStack(spacing: Spacing.medium) {
        if case .ready(let archive) = row.export {
          ShareButton(archive: archive)
        }
        if row.canExport {
          Menu {
            Button(action: export) {
              Label {
                Text("Export", bundle: .module, comment: "Data screen: makes a zip of the applet's data.")
              } icon: {
                Image(systemName: "doc.zipper")
              }
            }
            Button(role: .destructive, action: moveAside) {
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
          } label: {
            Label {
              Text(
                "Actions",
                bundle: .module,
                comment: "Data screen: the menu of what can be done with the data."
              )
            } icon: {
              Image(systemName: "ellipsis.circle")
            }
            .labelStyle(.iconOnly)
          }
          .buttonStyle(.borderless)
          .pointerHover()
        }
      }
    }
  }
}

private struct QuarantineRowView: View {
  let row: QuarantineRow
  let export: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    // At the accessibility text sizes, the action goes below the details.
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.small))
      : AnyLayout(HStackLayout(spacing: Spacing.medium))
    layout {
      Label {
        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
          name
          HStack(spacing: Spacing.xSmall) {
            if let movedAt = row.movedAt {
              Text(movedAt, format: .dateTime.year().month().day().hour().minute())
            }
            SizeText(size: row.size)
          }
          .font(.footnote)
          .foregroundStyle(.secondary)
          reason
            .font(.footnote)
          if let item = row.item {
            Text(verbatim: item)
              .font(.footnote.monospaced())
              .foregroundStyle(.secondary)
          }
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
      Text(verbatim: row.entry.applet.rawValue)
    }
  }

  @ViewBuilder private var reason: some View {
    if let reason = row.reason {
      Text(verbatim: reason)
    } else {
      Text(
        "Reason unknown",
        bundle: .module,
        comment: "Data screen: the record of why this data was moved aside cannot be read."
      )
      .foregroundStyle(.secondary)
    }
  }

  @ViewBuilder private var action: some View {
    switch row.export {
    case .none:
      Button(action: export) {
        Text("Export", bundle: .module, comment: "Data screen: makes a zip of the applet's data.")
      }
      .buttonStyle(.borderless)
      .pointerHover()
    case .exporting:
      ExportingProgress()
    case .ready(let archive):
      ShareButton(archive: archive)
    }
  }
}

/// The size of a sandbox. The info sheet shows it too.
struct SizeText: View {
  let size: DataRow.Size

  var body: some View {
    switch size {
    case .noData:
      Text("No data", bundle: .module, comment: "Data screen: the applet has never kept anything.")
    case .bytes(let byteCount):
      Text(byteCount, format: .byteCount(style: .file))
    case .unknown:
      Text("Size unknown", bundle: .module, comment: "Data screen: the applet's data could not be read.")
    }
  }
}

/// The spinner while a zip is made. The info sheet shows it too.
struct ExportingProgress: View {
  var body: some View {
    ProgressView()
      .accessibilityLabel(
        Text("Exporting", bundle: .module, comment: "Data screen: the zip is being made.")
      )
  }
}

/// Shares the zip that Export made. The info sheet shows it too.
struct ShareButton: View {
  let archive: URL

  var body: some View {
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
