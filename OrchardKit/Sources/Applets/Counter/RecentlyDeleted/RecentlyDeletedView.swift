import ComposableArchitecture
import DesignSystem
import SwiftUI

struct RecentlyDeletedView: View {
  let store: StoreOf<RecentlyDeletedFeature>

  /// Sends a view action. `@ViewAction` needs a public store, and the feature is internal.
  private func send(_ action: RecentlyDeletedFeature.Action.View) {
    store.send(.view(action))
  }

  var body: some View {
    Group {
      if store.counters.isEmpty {
        EmptyState(
          Text(
            "No deleted counters",
            bundle: .module,
            comment: "Counter: Recently Deleted when no counter is deleted."
          ),
          systemImage: "trash",
          message: Text(
            "A counter that you delete waits here until you restore it.",
            bundle: .module,
            comment: "Counter: the message in Recently Deleted when no counter is deleted."
          )
        )
      } else {
        List {
          ForEach(store.counters) { counter in
            DeletedRow(counter: counter) {
              send(.restoreButtonTapped(counter.id))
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
          "Counter: the title of the screen with the deleted counters, and the label of its toolbar button."
      )
    )
  }
}

/// One deleted counter: its title and its count, then Restore.
private struct DeletedRow: View {
  let counter: Counter
  let restore: () -> Void

  var body: some View {
    HStack(spacing: Spacing.medium) {
      VStack(alignment: .leading) {
        Text(counter.title)
        Text(counter.count, format: .number)
          .font(.subheadline.monospacedDigit())
          .foregroundStyle(.secondary)
      }
      .accessibilityElement(children: .combine)
      Spacer(minLength: Spacing.small)
      Button(action: restore) {
        Text("Restore", bundle: .module, comment: "Counter: puts a deleted counter back in the list.")
      }
      .buttonStyle(.bordered)
      .pointerHover()
    }
  }
}
