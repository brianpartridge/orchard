import ComposableArchitecture
import DesignSystem
import SwiftUI

/// The zones of the chosen home, and the Refresh button.
@ViewAction(for: DashboardFeature.self)
struct DashboardView: View {
  @Bindable var store: StoreOf<DashboardFeature>

  /// How a zone expands or collapses, as in the old app.
  private static let expandAnimation = Animation.spring(response: 0.4, dampingFraction: 0.85)

  var body: some View {
    content
      .toolbar {
        ToolbarItem(placement: .primaryAction) {
          Button {
            send(.refreshButtonTapped)
          } label: {
            Label {
              Text(
                "Refresh",
                bundle: .module,
                comment: "Comfort Zone: the button that reads every value on screen again."
              )
            } icon: {
              Image(systemName: "arrow.clockwise")
            }
          }
          .disabled(store.isRefreshing)
        }
      }
      .sheet(item: $store.scope(\.destination?.cardSheet, action: \.destination.cardSheet)) { sheet in
        CardSheetView(store: sheet)
      }
  }

  @ViewBuilder private var content: some View {
    let rows = store.rows
    if rows.isEmpty {
      EmptyState(
        Text(
          "Nothing to Show",
          bundle: .module,
          comment: "Comfort Zone: the title when no zone of the home has a card."
        ),
        systemImage: "square.stack.3d.up",
        message: Text(
          "No zone in this home has climate, lights, valves, or locks.",
          bundle: .module,
          comment: "Comfort Zone: the message when no zone of the home has a card."
        )
      )
    } else {
      ScrollView {
        // Lazy, so that only the rows on screen appear and watch their zones.
        LazyVStack(spacing: Spacing.medium) {
          ForEach(rows) { row in
            ZoneRowView(
              row: row,
              onHeaderTap: { send(.zoneHeaderTapped(row.id), animation: Self.expandAnimation) },
              onCollapsedCardTap: {
                send(.collapsedCardTapped(zoneID: row.id), animation: Self.expandAnimation)
              },
              onCardTap: { kind in send(.cardTapped(zoneID: row.id, kind: kind)) },
              onPresetTap: { id in send(.presetTapped(zoneID: row.id, presetID: id)) },
              onManagePresetsTap: { send(.managePresetsButtonTapped) },
              onStarTap: { send(.starButtonTapped(zoneID: row.id)) }
            )
            .onAppear { send(.zoneAppeared(row.id)) }
            .onDisappear { send(.zoneDisappeared(row.id)) }
          }
        }
        .padding(Spacing.large)
      }
    }
  }
}
