import ComposableArchitecture
import Foundation
import HomeKitClient

/// The sheet of a card: its summary, then every accessory of the card's kind
/// in its sections, with live values. The design is the old app's
/// `DashboardExpandedViews.swift`.
@Reducer struct CardSheetFeature {
  @ObservableState struct State: Equatable {
    let kind: CardKind
    /// The card's zone. The dashboard gives it again after each update of the home.
    var zone: DashboardZone
    /// The newest value of each characteristic, from the dashboard when the
    /// sheet opens, then from the sheet's own watch and the dashboard's refreshes.
    var values: CharacteristicValues
    /// Whether a refresh of the dashboard runs.
    var isRefreshing = false
    /// The characteristics that the sheet's watch changed while a refresh ran.
    /// Their values are newer than the refresh's reads, so the sheet keeps them.
    var idsChangedDuringRefresh: Set<UUID> = []

    /// "<card> · <zone>".
    var title: String {
      String(
        localized: "\(kind.title) · \(zone.name)",
        bundle: .module,
        comment:
          "Comfort Zone: the title of a card's sheet. The first value is the card, such as “Lights”, the second the zone."
      )
    }

    /// What the card shows, for the top of the sheet.
    var summary: CardSummary {
      CardSummary(kind, zone: zone, values: values)
    }

    /// Every accessory of the card's kind, in its sections.
    var sections: [SheetSection] {
      SheetSections.sections(of: kind, in: zone, values: values)
    }

    /// The characteristics that the card watches, and so the sheet too.
    var watchedIDs: Set<UUID> {
      Set(zone.cards.first { $0.kind == kind }?.watchedIDs ?? [])
    }
  }

  enum Action: ViewAction {
    /// A refresh of the dashboard ended, with each read that the dashboard kept.
    /// A value that the sheet's watch changed while the reads ran is newer, and stays.
    case refreshFinished(CharacteristicValues)
    /// A refresh of the dashboard started.
    case refreshStarted
    /// A watch gave a new value.
    case valueChanged(CharacteristicUpdate)
    /// An update of the home gave a new version of the sheet's zone.
    case zoneUpdated(DashboardZone)
    case view(View)

    @CasePathable
    enum View: Equatable {
      case doneButtonTapped
      /// The sheet is on screen. Its watch runs until the sheet closes.
      case task
    }
  }

  enum CancelID: Hashable {
    /// The sheet's watch of its card. The dashboard's rows watch with their own ids.
    case watch
  }

  @Dependency(\.dismiss) var dismiss
  @Dependency(\.homeKit) var homeKit

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .refreshFinished(let values):
        let changed = state.idsChangedDuringRefresh
        state.values.merge(values.filter { !changed.contains($0.key) }) { _, new in new }
        state.idsChangedDuringRefresh = []
        state.isRefreshing = false
        return .none

      case .refreshStarted:
        state.idsChangedDuringRefresh = []
        state.isRefreshing = true
        return .none

      case .valueChanged(let update):
        state.values[update.id] = update.value
        if state.isRefreshing {
          state.idsChangedDuringRefresh.insert(update.id)
        }
        return .none

      case .zoneUpdated(let zone):
        let before = state.watchedIDs
        state.zone = zone
        guard state.watchedIDs != before else { return .none }
        return watch(state.watchedIDs)

      case .view(.doneButtonTapped):
        return .run { _ in await dismiss() }

      case .view(.task):
        return watch(state.watchedIDs)
      }
    }
  }

  /// Watches `ids` until the sheet closes, in place of the watch before.
  /// Closing the sheet ends it, because `ifLet` cancels every effect of the sheet.
  private func watch(_ ids: Set<UUID>) -> Effect<Action> {
    .run { [homeKit] send in
      for await update in homeKit.watch(ids) {
        await send(.valueChanged(update))
      }
    }
    .cancellable(id: CancelID.watch, cancelInFlight: true)
  }
}
