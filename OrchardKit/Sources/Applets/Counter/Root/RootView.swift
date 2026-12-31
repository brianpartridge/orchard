import ComposableArchitecture
import DesignSystem
import SwiftUI

public struct RootView: View {
  @Bindable var store: StoreOf<RootFeature>

  /// Sends a view action. `@ViewAction` needs a public store, and the feature is internal.
  private func send(_ action: RootFeature.Action.View) {
    store.send(.view(action))
  }

  public var body: some View {
    NavigationStack {
      Group {
        switch store.databaseStatus {
        case .open where store.counters.isEmpty:
          EmptyState(
            Text("No counters yet", bundle: .module, comment: "Counter: the list when it has no counters."),
            systemImage: "plus.forwardslash.minus"
          ) {
            Button {
              send(.addButtonTapped)
            } label: {
              Text(
                "Add Counter",
                bundle: .module,
                comment: "Counter: the button that opens the sheet for a new counter."
              )
            }
            .buttonStyle(.borderedProminent)
          }
        case .open:
          list
        case .unavailable:
          EmptyState(
            Text(
              "Your counters are safe",
              bundle: .module,
              comment: "Counter: the title when Counter cannot open its data."
            ),
            systemImage: "lock.shield",
            message: Text(
              "Counter could not open its data, so it left the data unchanged. In Settings, Data, you can export it, or move the data aside and start empty.",
              bundle: .module,
              comment:
                "Counter: the message when Counter cannot open its data. Settings is Orchard's Settings screen."
            )
          )
        }
      }
      .navigationTitle(
        Text(
          "Counter",
          bundle: .module,
          comment: "The name of the Counter applet, on its tile, and the title of the list of counters."
        )
      )
      .toolbar {
        if store.databaseStatus == .open {
          ToolbarItem(placement: .primaryToolbarItem) {
            Button {
              send(.recentlyDeletedButtonTapped)
            } label: {
              Label {
                Text(
                  "Recently Deleted",
                  bundle: .module,
                  comment:
                    "Counter: the title of the screen with the deleted counters, and the label of its toolbar button."
                )
              } icon: {
                Image(systemName: "trash")
              }
            }
            .pointerHover()
          }
          ToolbarItem(placement: .primaryToolbarItem) {
            Button {
              send(.addButtonTapped)
            } label: {
              Label {
                Text(
                  "Add Counter",
                  bundle: .module,
                  comment: "Counter: the button that opens the sheet for a new counter."
                )
              } icon: {
                Image(systemName: "plus")
              }
            }
            .pointerHover()
            .keyboardShortcut("n", modifiers: .command)
          }
        }
      }
      .navigationDestination(item: $store.scope(\.recentlyDeleted, action: \.recentlyDeleted)) { store in
        RecentlyDeletedView(store: store)
      }
    }
    .sheet(item: $store.scope(\.edit, action: \.edit)) { store in
      EditView(store: store)
    }
    .alert($store.scope(\.alert, action: \.alert))
    .task { await store.send(.view(.task)).finish() }
  }

  private var list: some View {
    ScrollViewReader { proxy in
      List {
        ForEach(store.counters) { counter in
          CounterRow(
            counter: counter,
            rename: { send(.titleTapped(counter.id)) },
            decrement: { send(.decrementButtonTapped(counter.id)) },
            increment: { send(.incrementButtonTapped(counter.id)) }
          )
          .id(counter.id)
          .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
              send(.deleteButtonTapped(counter.id))
            } label: {
              Label {
                Text(
                  "Delete",
                  bundle: .module,
                  comment: "Counter: moves a counter to Recently Deleted, where it can be restored."
                )
              } icon: {
                Image(systemName: "trash")
              }
            }
          }
        }
        // A long press on a row picks it up, with no Edit button.
        .reorderable { offsets, destination in
          send(.moved(offsets, to: destination))
        }
      }
      .onChange(of: store.scrollTarget, initial: true) { _, target in
        guard let target else { return }
        withAnimation {
          proxy.scrollTo(target, anchor: .center)
        }
        send(.scrolledToTarget)
      }
    }
  }
}

/// One counter: its title, which renames it on a tap, then the decrement
/// button, the value and the increment button. When the row is too narrow,
/// the buttons move under the title.
///
/// VoiceOver reads the title and the value together, as one element that
/// swipes up and down to change the count.
private struct CounterRow: View {
  let counter: Counter
  let rename: () -> Void
  let decrement: () -> Void
  let increment: () -> Void

  /// How small a value under the title may get. At half size, a count with
  /// all 19 digits still reads at the largest text size. A smaller one would
  /// be too small to read, so the row cuts it off instead.
  private static let smallestValueScale: CGFloat = 0.5

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: Spacing.medium) {
        title
        Spacer(minLength: Spacing.small)
        controls(isStacked: false)
      }
      VStack(alignment: .leading, spacing: Spacing.small) {
        title
        HStack {
          Spacer(minLength: 0)
          controls(isStacked: true)
        }
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(counter.title))
    .accessibilityValue(Text(counter.count, format: .number))
    // At the largest or the smallest number, the step changes nothing.
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: increment()
      case .decrement: decrement()
      @unknown default: break
      }
    }
    .accessibilityAction(
      named: Text("Rename", bundle: .module, comment: "Counter: the VoiceOver action that renames a counter.")
    ) {
      rename()
    }
  }

  private var title: some View {
    Button(action: rename) {
      Text(counter.title)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }

  /// The buttons and the value. On one line with the title, the value keeps
  /// its whole width, so `ViewThatFits` measures it. Under the title, the row
  /// has its whole width, and a value that is still too wide gets smaller.
  private func controls(isStacked: Bool) -> some View {
    HStack(spacing: Spacing.small) {
      Button(action: decrement) {
        Label {
          Text("Subtract 1", bundle: .module, comment: "Counter: the button that takes 1 from a count.")
        } icon: {
          Image(systemName: "minus.circle")
        }
      }
      .disabled(!counter.canDecrement)
      .pointerHover()

      Text(counter.count, format: .number)
        .font(.title3.monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(isStacked ? Self.smallestValueScale : 1)
        .fixedSize(horizontal: !isStacked, vertical: false)

      Button(action: increment) {
        Label {
          Text("Add 1", bundle: .module, comment: "Counter: the button that adds 1 to a count.")
        } icon: {
          Image(systemName: "plus.circle")
        }
      }
      .disabled(!counter.canIncrement)
      .pointerHover()
    }
    .labelStyle(.iconOnly)
    .font(.title2)
    .buttonStyle(.borderless)
  }
}
