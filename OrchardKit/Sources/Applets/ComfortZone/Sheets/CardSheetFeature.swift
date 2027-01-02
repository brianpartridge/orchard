import ComposableArchitecture
import Foundation
import HomeKitClient

/// The sheet of a card: its summary, then every accessory of the card's kind
/// in its sections, with live values. The design is the old app's
/// `DashboardExpandedViews.swift`.
@Reducer struct CardSheetFeature {
  @ObservableState struct State: Equatable {
    /// The sheet that Configure opened over this one.
    @Presents var destination: CardSheetDestination.State?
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
    /// Whether the root applies writes to the zone. Change it with ``setApplying(_:)``.
    private(set) var isApplying = false

    init(
      kind: CardKind,
      zone: DashboardZone,
      values: CharacteristicValues,
      isRefreshing: Bool = false,
      isApplying: Bool = false
    ) {
      self.kind = kind
      self.zone = zone
      self.values = values
      self.isRefreshing = isRefreshing
      self.isApplying = isApplying
    }

    /// Whether the sheet has Configure: the climate card's and the lights card's.
    var showsConfigure: Bool {
      kind == .climate || kind == .lights
    }

    /// Sets whether the root applies writes to the zone, here and in the
    /// sheet that Configure opened.
    mutating func setApplying(_ isApplying: Bool) {
      self.isApplying = isApplying
      switch destination {
      case .climate: destination?.modify(\.climate) { $0.isApplying = isApplying }
      case .lights: destination?.modify(\.lights) { $0.isApplying = isApplying }
      case nil: break
      }
    }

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
    case delegate(Delegate)
    case destination(PresentationAction<CardSheetDestination.Action>)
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
    enum Delegate: Equatable {
      /// The sheet that Configure opened applies writes to the zone. The
      /// dashboard closes the sheets, and the root runs them.
      case apply(zoneID: UUID, rooms: [RoomWrites])
    }

    @CasePathable
    enum View: Equatable {
      case configureButtonTapped
      case doneButtonTapped
      /// The sheet is on screen. Its watch runs until the sheet closes.
      case task
    }
  }

  enum CancelID: Hashable {
    /// The sheet's watch of its card. The dashboard's rows watch with their own ids.
    case watch
  }

  @Dependency(\.comfortZoneDatabaseStatus) var databaseStatus
  @Dependency(\.dismiss) var dismiss
  @Dependency(\.homeKit) var homeKit
  @Dependency(\.locale) var locale

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .delegate:
        return .none

      case .destination(.presented(.climate(.delegate(.apply(let zoneID, let rooms))))),
        .destination(.presented(.lights(.delegate(.apply(let zoneID, let rooms))))):
        return .send(.delegate(.apply(zoneID: zoneID, rooms: rooms)))

      case .destination:
        return .none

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
        switch state.destination {
        case .climate: state.destination?.modify(\.climate) { $0.zone = zone }
        case .lights: state.destination?.modify(\.lights) { $0.zone = zone }
        case nil: break
        }
        guard state.watchedIDs != before else { return .none }
        return watch(state.watchedIDs)

      case .view(.configureButtonTapped):
        // Save as Preset is not there when the database did not open.
        let savesPresets = databaseStatus == .open
        switch state.kind {
        case .climate:
          state.destination = .climate(
            ClimateSheetFeature.State(
              zone: state.zone,
              isApplying: state.isApplying,
              locale: locale,
              savesPresets: savesPresets
            )
          )
        case .lights:
          state.destination = .lights(
            LightsSheetFeature.State(
              zone: state.zone,
              isApplying: state.isApplying,
              savesPresets: savesPresets
            )
          )
        case .valves, .locks:
          break
        }
        return .none

      case .view(.doneButtonTapped):
        return .run { _ in await dismiss() }

      case .view(.task):
        return watch(state.watchedIDs)
      }
    }
    .ifLet(\.$destination, action: \.destination) {
      CardSheetDestination.body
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
