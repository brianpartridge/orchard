import ComposableArchitecture
import DesignSystem
import SwiftUI

/// Manage Presets, as the old `ConfigurationsManageSheet`: the presets, each
/// with Rename and Delete as swipe actions and in the context menu, Done, and
/// the trash button of Recently Deleted.
@ViewAction(for: ManagePresetsFeature.self)
struct ManagePresetsView: View {
  @Bindable var store: StoreOf<ManagePresetsFeature>

  var body: some View {
    NavigationStack {
      content
        .navigationTitle(
          Text(
            "Presets",
            bundle: .module,
            comment: "Comfort Zone: the title of Manage Presets."
          )
        )
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button {
              send(.doneButtonTapped)
            } label: {
              Text("Done", bundle: .module, comment: "Comfort Zone: closes Manage Presets.")
            }
          }
          if store.isDataAvailable {
            ToolbarItem(placement: .primaryAction) {
              Button {
                send(.recentlyDeletedButtonTapped)
              } label: {
                Label {
                  Text(
                    "Recently Deleted",
                    bundle: .module,
                    comment:
                      "Comfort Zone: the title of the screen with the deleted presets, and the label of its button in Manage Presets."
                  )
                } icon: {
                  Image(systemName: "trash")
                }
              }
            }
          }
        }
        .navigationDestination(item: $store.scope(\.recentlyDeleted, action: \.recentlyDeleted)) { store in
          RecentlyDeletedView(store: store)
        }
        .alert(
          Text(
            "Rename Preset",
            bundle: .module,
            comment: "Comfort Zone: the title of the alert that renames a preset."
          ),
          isPresented: $store.isRenaming.sending(\.view.renamingChanged)
        ) {
          TextField(text: $store.name.sending(\.view.nameChanged)) {
            Text("Name", bundle: .module, comment: "Comfort Zone: the field for the name of a preset.")
          }
          Button {
            send(.saveTapped)
          } label: {
            Text(
              "Save",
              bundle: .module,
              comment: "Comfort Zone: saves the preset under the name in the alert."
            )
          }
          .disabled(!store.canSave)
          Button(role: .cancel) {
          } label: {
            Text(
              "Cancel",
              bundle: .module,
              comment:
                "Comfort Zone: closes the sheet that Configure opened, or the alert that names a preset, and changes nothing."
            )
          }
        }
    }
  }

  @ViewBuilder private var content: some View {
    let rows = store.rows
    if !store.isDataAvailable {
      EmptyState(
        Text(
          "Your presets are safe",
          bundle: .module,
          comment: "Comfort Zone: the title of Manage Presets when its data could not open."
        ),
        systemImage: "externaldrive.badge.exclamationmark",
        message: Text(
          "Comfort Zone could not open its data, so it left the data unchanged. In Settings, Data, you can export it, or move the data aside and start empty.",
          bundle: .module,
          comment:
            "Comfort Zone: the message of Manage Presets when its data could not open. Settings, Data is Orchard's own Settings screen."
        )
      )
    } else if rows.isEmpty {
      EmptyState(
        Text(
          "No Presets",
          bundle: .module,
          comment: "Comfort Zone: the title of Manage Presets with no preset."
        ),
        systemImage: "bookmark",
        message: Text(
          "Use Save as Preset in a climate or lights sheet to keep the settings for another time.",
          bundle: .module,
          comment: "Comfort Zone: the message of Manage Presets with no preset."
        )
      )
    } else {
      List {
        ForEach(rows) { row in
          PresetRowView(row: row)
            .swipeActions(edge: .trailing) {
              deleteButton(row.id)
              renameButton(row.id)
                .tint(.accentColor)
            }
            .contextMenu {
              renameButton(row.id)
              deleteButton(row.id)
            }
        }
      }
    }
  }

  private func renameButton(_ id: Preset.ID) -> some View {
    Button {
      send(.renameButtonTapped(id))
    } label: {
      Label {
        Text(
          "Rename",
          bundle: .module,
          comment: "Comfort Zone: gives a preset a new name, in Manage Presets."
        )
      } icon: {
        Image(systemName: "pencil")
      }
    }
  }

  private func deleteButton(_ id: Preset.ID) -> some View {
    Button(role: .destructive) {
      send(.deleteButtonTapped(id))
    } label: {
      Label {
        Text(
          "Delete",
          bundle: .module,
          comment: "Comfort Zone: moves a preset to Recently Deleted, in Manage Presets."
        )
      } icon: {
        Image(systemName: "trash")
      }
    }
  }
}

/// A preset in Manage Presets or Recently Deleted: its symbol, its name and
/// its summary.
struct PresetRowView: View {
  let row: PresetRow

  var body: some View {
    HStack(spacing: Spacing.medium) {
      Image(systemName: row.symbol)
        .foregroundStyle(.tint)
        .accessibilityHidden(true)
      VStack(alignment: .leading) {
        Text(row.name)
          .font(.headline)
        Text(row.summary)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
