import ComposableArchitecture
import DesignSystem
import SwiftUI

/// Recently Deleted, as Counter's: each deleted preset, the newest deletion
/// first, with Restore.
@ViewAction(for: RecentlyDeletedFeature.self)
struct RecentlyDeletedView: View {
  let store: StoreOf<RecentlyDeletedFeature>

  var body: some View {
    Group {
      let rows = store.rows
      if rows.isEmpty {
        EmptyState(
          Text(
            "No deleted presets",
            bundle: .module,
            comment: "Comfort Zone: Recently Deleted when no preset is deleted."
          ),
          systemImage: "trash"
        )
      } else {
        List {
          ForEach(rows) { row in
            DeletedPresetRow(row: row) {
              send(.restoreButtonTapped(row.id))
            }
          }
        }
      }
    }
    .navigationTitle(
      Text(
        "Recently Deleted",
        bundle: .module,
        comment:
          "Comfort Zone: the title of the screen with the deleted presets, and the label of its button in Manage Presets."
      )
    )
  }
}

/// One deleted preset, then Restore. When the row is too narrow, for example
/// at a large text size, Restore moves under the preset.
private struct DeletedPresetRow: View {
  let row: PresetRow
  let restore: () -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: Spacing.medium) {
        PresetRowView(row: row)
        Spacer(minLength: Spacing.small)
        restoreButton
      }
      VStack(alignment: .leading, spacing: Spacing.small) {
        PresetRowView(row: row)
        restoreButton
      }
    }
  }

  private var restoreButton: some View {
    Button(action: restore) {
      Text(
        "Restore",
        bundle: .module,
        comment: "Comfort Zone: puts a deleted preset back in Manage Presets and the presets menus."
      )
    }
    .buttonStyle(.bordered)
    .pointerHover()
  }
}
