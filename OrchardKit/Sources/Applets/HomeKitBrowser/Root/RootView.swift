import ComposableArchitecture
import DesignSystem
import HomeKitClient
import SwiftUI
import UniformTypeIdentifiers

public struct RootView: View {
  @Bindable var store: StoreOf<RootFeature>

  public var body: some View {
    content
      .task { await store.send(.view(.task)).finish() }
  }

  @ViewBuilder private var content: some View {
    switch store.content {
    case .loading:
      NavigationStack {
        ProgressView {
          Text(
            "Loading…",
            bundle: .module,
            comment: "HomeKit Browser: shown while HomeKit has not given the homes yet."
          )
        }
      }
    case .noAccess:
      NavigationStack {
        EmptyState(
          Text(
            "No Access to Home Data",
            bundle: .module,
            comment: "HomeKit Browser: the title when Orchard may not read the Home data."
          ),
          systemImage: "lock.shield",
          message: Text(
            "Orchard needs access to your Home data to show your homes. You can allow it in Settings.",
            bundle: .module,
            comment:
              "HomeKit Browser: the message when Orchard may not read the Home data. Settings is the Settings app."
          )
        ) {
          Button {
            store.send(.view(.openSettingsButtonTapped))
          } label: {
            Text(
              "Open Settings",
              bundle: .module,
              comment: "HomeKit Browser: the button that opens Orchard's page in the Settings app."
            )
          }
        }
      }
    case .noHomes:
      NavigationStack {
        EmptyState(
          Text("No Homes", bundle: .module, comment: "HomeKit Browser: the title when HomeKit has no home."),
          systemImage: "house",
          message: Text(
            "Homes that you add in the Home app show here.",
            bundle: .module,
            comment: "HomeKit Browser: the message when HomeKit has no home."
          )
        )
      }
    case .browser(let home):
      Group {
        if let snapshot = store.snapshot,
          let snapshotStore = store.scope(\.snapshotBrowser, action: \.snapshot)
        {
          BrowserView(store: snapshotStore) {
            homeMenu(home)
          } snapshotMenu: {
            snapshotMenu
          } banner: {
            SnapshotBanner(fileName: snapshot.fileName) {
              store.send(.view(.returnToLiveButtonTapped))
            }
          }
        } else if let browserStore = store.scope(\.browser, action: \.browser) {
          BrowserView(store: browserStore) {
            homeMenu(home)
          } snapshotMenu: {
            snapshotMenu
          } banner: {
            EmptyView()
          }
        }
      }
      .fileExporter(
        isPresented: $store.isExporting.sending(\.view.exportSheetPresented),
        document: store.export?.document,
        contentType: .json,
        defaultFilename: store.export?.fileName
      ) { result in
        store.send(.view(.exportFinished(result)))
      }
      .fileImporter(
        isPresented: $store.isPickingSnapshot.sending(\.view.snapshotPickerPresented),
        allowedContentTypes: [.json],
        allowsMultipleSelection: false
      ) { result in
        switch result {
        case .success(let urls):
          store.send(.view(.snapshotPicked(urls)))
        case .failure:
          store.send(.view(.snapshotPickFailed))
        }
      } onCancellation: {
        store.send(.view(.snapshotPickCancelled))
      }
      .alert($store.scope(\.alert, action: \.alert))
    }
  }

  /// The Snapshot menu: Export Snapshot… while a live home is chosen, and
  /// Open Snapshot….
  private var snapshotMenu: some View {
    Menu {
      if store.canExport {
        Button {
          store.send(.view(.exportSnapshotButtonTapped))
        } label: {
          Label {
            Text(
              "Export Snapshot…",
              bundle: .module,
              comment: "HomeKit Browser: saves the live home as a snapshot file where the user picks."
            )
          } icon: {
            Image(systemName: "arrow.down.doc")
          }
        }
      }
      Button {
        store.send(.view(.openSnapshotButtonTapped))
      } label: {
        Label {
          Text(
            "Open Snapshot…",
            bundle: .module,
            comment: "HomeKit Browser: picks a snapshot file and shows it in place of the live home."
          )
        } icon: {
          Image(systemName: "arrow.up.doc")
        }
      }
    } label: {
      Label {
        Text(
          "Snapshot",
          bundle: .module,
          comment: "HomeKit Browser: the menu that exports and opens snapshot files."
        )
      } icon: {
        Image(systemName: "doc")
      }
    }
  }

  /// A menu of the homes, in HomeKit's order, with the chosen home's name.
  private func homeMenu(_ home: Home) -> some View {
    Menu {
      Picker(selection: $store.chosenHomeID.sending(\.view.homeChosen)) {
        ForEach(store.homes, id: \.id) { home in
          Text(home.name).tag(Optional(home.id))
        }
      } label: {
        Text(
          "Home",
          bundle: .module,
          comment:
            "HomeKit Browser: a home, as the name of the home menu, as the kind of a node in its details, and as a section of the details."
        )
      }
    } label: {
      Label(home.name, systemImage: "house")
    }
  }
}
