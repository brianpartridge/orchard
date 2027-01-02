import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import os

/// The zones of the chosen home, with their cards, collapsed or expanded.
/// The zones on screen watch their values, and Refresh reads them again.
@Reducer struct DashboardFeature {
  @ObservableState struct State: Equatable, Identifiable {
    /// The home of the dashboard. Change it with ``Action/homeUpdated(_:)``.
    var home: Home
    /// The zones of ``home`` that have a card, in name order, made again
    /// only when the home changes.
    var zones: [DashboardZone]
    /// The newest value of each characteristic that a watch or a refresh gave.
    var values: CharacteristicValues = [:]
    /// The expanded zones, also those of other homes, as `expandedZones.v1` has them.
    var expandedZoneIDs: Set<UUID>
    /// The zones whose rows are on screen. Each one watches its cards.
    var visibleZoneIDs: Set<UUID> = []
    /// Whether a refresh runs. The Refresh button is off while it does.
    var isRefreshing = false
    /// The characteristics that a watch changed while a refresh ran. Their
    /// values are newer than the refresh's reads, so the refresh keeps them.
    var idsChangedDuringRefresh: Set<UUID> = []

    init(home: Home, expandedZoneIDs: Set<UUID> = []) {
      self.home = home
      self.zones = Self.zones(in: home)
      self.expandedZoneIDs = expandedZoneIDs
    }

    /// The home's id. When the root shows another home, `ifLet` sees a new
    /// identity and cancels the watches of the old one.
    var id: UUID { home.id }

    /// The rows of the zones, in name order.
    var rows: [ZoneRow] {
      zones.map { zone in
        ZoneRow(
          id: zone.id,
          name: zone.name,
          isExpanded: expandedZoneIDs.contains(zone.id),
          showsWarning: zone.showsWarning(values: values),
          cards: zone.cards.map { CardSummary($0.kind, zone: zone, values: values) }
        )
      }
    }

    /// The characteristics that the zones on screen watch, and that Refresh reads.
    var visibleCharacteristicIDs: Set<UUID> {
      Set(zones.filter { visibleZoneIDs.contains($0.id) }.flatMap(\.watchedIDs))
    }

    /// The zones of `home` that have a card, in `localizedStandardCompare`
    /// order of their names, then by id.
    static func zones(in home: Home) -> [DashboardZone] {
      DashboardZones.zones(in: home).sortedByName(\.name, id: \.id)
    }
  }

  /// A zone's row: its header, and its cards or their icons.
  struct ZoneRow: Equatable, Identifiable {
    var id: UUID
    var name: String
    var isExpanded: Bool
    /// Whether the header shows the warning, because units heat and cool at once.
    var showsWarning: Bool
    var cards: [CardSummary]
  }

  enum Action: ViewAction {
    /// HomeKit gave a new version of the home.
    case homeUpdated(Home)
    /// A refresh ended, with each value that a read gave. A value that a
    /// watch changed while the reads ran is newer, and stays.
    case refreshFinished(CharacteristicValues)
    /// A watch gave a new value.
    case valueChanged(CharacteristicUpdate)
    case view(View)

    @CasePathable
    enum View: Equatable {
      /// The user tapped an icon of a collapsed zone.
      case collapsedCardTapped(zoneID: UUID)
      case refreshButtonTapped
      /// The row of the zone came on screen.
      case zoneAppeared(UUID)
      /// The row of the zone left the screen.
      case zoneDisappeared(UUID)
      /// The user tapped the header of a zone.
      case zoneHeaderTapped(UUID)
    }
  }

  enum CancelID: Hashable {
    /// The watch of a zone's cards, by the zone's id.
    case zone(UUID)
  }

  @Dependency(\.appletLogger) var logger
  @Dependency(\.homeKit) var homeKit
  @Dependency(\.keyValueStore) var keyValueStore

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .homeUpdated(let home):
        let before = state.zones
        state.home = home
        state.zones = State.zones(in: home)
        return restartChangedWatches(before: before, state: &state)

      case .refreshFinished(let values):
        let changed = state.idsChangedDuringRefresh
        state.values.merge(values.filter { !changed.contains($0.key) }) { _, new in new }
        state.idsChangedDuringRefresh = []
        state.isRefreshing = false
        return .none

      case .valueChanged(let update):
        state.values[update.id] = update.value
        if state.isRefreshing {
          state.idsChangedDuringRefresh.insert(update.id)
        }
        return .none

      case .view(.collapsedCardTapped(let zoneID)):
        guard !state.expandedZoneIDs.contains(zoneID) else { return .none }
        state.expandedZoneIDs.insert(zoneID)
        saveExpandedZones(state.expandedZoneIDs)
        return .none

      case .view(.refreshButtonTapped):
        let ids = state.visibleCharacteristicIDs
        guard !state.isRefreshing, !ids.isEmpty else { return .none }
        state.isRefreshing = true
        return refresh(ids)

      case .view(.zoneAppeared(let id)):
        guard let zone = state.zones.first(where: { $0.id == id }) else { return .none }
        state.visibleZoneIDs.insert(id)
        return watch(zone)

      case .view(.zoneDisappeared(let id)):
        state.visibleZoneIDs.remove(id)
        return .cancel(id: CancelID.zone(id))

      case .view(.zoneHeaderTapped(let id)):
        if state.expandedZoneIDs.contains(id) {
          state.expandedZoneIDs.remove(id)
        } else {
          state.expandedZoneIDs.insert(id)
        }
        saveExpandedZones(state.expandedZoneIDs)
        return .none
      }
    }
  }

  /// Watches the cards of `zone` until its row leaves the screen, in place
  /// of a watch of the zone before.
  private func watch(_ zone: DashboardZone) -> Effect<Action> {
    .run { [homeKit, ids = Set(zone.watchedIDs)] send in
      for await update in homeKit.watch(ids) {
        await send(.valueChanged(update))
      }
    }
    .cancellable(id: CancelID.zone(zone.id), cancelInFlight: true)
  }

  /// After a new version of the home, watches again each zone on screen
  /// whose characteristics changed, and stops the watch of each zone on
  /// screen that is gone.
  private func restartChangedWatches(before: [DashboardZone], state: inout State) -> Effect<Action> {
    let effects = state.visibleZoneIDs.sorted { $0.uuidString < $1.uuidString }.compactMap {
      id -> Effect<Action>? in
      guard let zone = state.zones.first(where: { $0.id == id }) else {
        state.visibleZoneIDs.remove(id)
        return .cancel(id: CancelID.zone(id))
      }
      let old = before.first { $0.id == id }
      guard Set(old?.watchedIDs ?? []) != Set(zone.watchedIDs) else { return nil }
      return watch(zone)
    }
    return .merge(effects)
  }

  /// Reads each of `ids` again. A read that fails is logged by id, and the
  /// old value stays.
  private func refresh(_ ids: Set<UUID>) -> Effect<Action> {
    .run { [homeKit, logger] send in
      let values = await withTaskGroup(of: CharacteristicUpdate?.self) { group in
        for id in ids {
          group.addTask {
            do {
              return try await homeKit.readValue(id).map { CharacteristicUpdate(id: id, value: $0) }
            } catch {
              let error = error as NSError
              logger.error(
                "Could not read \(id.uuidString, privacy: .public): \(error.domain, privacy: .public) \(error.code, privacy: .public)"
              )
              return nil
            }
          }
        }
        var values: CharacteristicValues = [:]
        for await update in group {
          if let update {
            values[update.id] = update.value
          }
        }
        return values
      }
      await send(.refreshFinished(values))
    }
  }

  /// Saves `ids` as `expandedZones.v1`.
  ///
  /// The save is a fast write to the applet's own suite. It runs here, not in
  /// an effect, so two quick taps are saved in the order that they happened.
  private func saveExpandedZones(_ ids: Set<UUID>) {
    do {
      try keyValueStore.set(ExpandedZones(ids), forKey: ExpandedZones.key)
    } catch {
      logger.error("Could not save the expanded zones: \(String(describing: error), privacy: .public)")
    }
  }
}

extension DashboardZone {
  /// The characteristics that the zone's cards watch, card by card.
  var watchedIDs: [UUID] {
    cards.flatMap(\.watchedIDs)
  }
}
