import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import SQLiteData
import os

/// The zones of the chosen home, with their cards, collapsed or expanded.
/// The zones on screen watch their values, and Refresh reads them again.
/// Each zone's presets menu applies a preset that fits it.
@Reducer struct DashboardFeature {
  @ObservableState struct State: Equatable, Identifiable {
    /// The sheet on screen.
    @Presents var destination: DashboardDestination.State?
    /// The home of the dashboard. Change it with ``Action/homeUpdated(_:)``.
    var home: Home
    /// Every preset that is not deleted, in name order. It follows the
    /// database, so a preset that sync adds shows at once.
    ///
    /// A value, not the `@FetchAll` wrapper: the wrapper starts as
    /// `FetchAll()`, which reads every row of `\.defaultDatabase`, also when
    /// the database did not open.
    @ObservationStateIgnored var presets: FetchAll<Preset>
    /// Whether the zones have a presets menu. They do not when Comfort
    /// Zone's database did not open.
    let showsPresets: Bool
    /// The rows of `favoriteZones` that have no `deletedAt`, of every home. It
    /// follows the database, so a row that sync adds stars its zone at once.
    ///
    /// A value, not the `@FetchAll` wrapper, for the reason of ``presets``.
    @ObservationStateIgnored var favorites: FetchAll<FavoriteZone>
    /// Whether the zones have a star. They do not when Comfort Zone's
    /// database did not open.
    let showsStars: Bool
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
    /// The zones that the root applies writes to. Apply is off for them.
    /// Change it with ``setApplyingZoneIDs(_:)``.
    private(set) var applyingZoneIDs: Set<UUID>

    /// A dashboard of `home`.
    ///
    /// - Parameter presets: The presets, such as `FetchAll(Preset.listed)`,
    ///   or `nil` when the database did not open. Then the zones have no
    ///   presets menu, and nothing reads the file.
    /// - Parameter favorites: The stars, such as `FetchAll(FavoriteZone.live)`,
    ///   or `nil` when the database did not open. Then the zones have no
    ///   star, and they are in name order.
    init(
      home: Home,
      expandedZoneIDs: Set<UUID> = [],
      applyingZoneIDs: Set<UUID> = [],
      presets: FetchAll<Preset>? = nil,
      favorites: FetchAll<FavoriteZone>? = nil
    ) {
      self.home = home
      self.zones = Self.zones(in: home)
      self.expandedZoneIDs = expandedZoneIDs
      self.applyingZoneIDs = applyingZoneIDs
      self.showsPresets = presets != nil
      self.presets = presets ?? .readingNothing
      self.showsStars = favorites != nil
      self.favorites = favorites ?? .readingNothing
    }

    /// The names of the zones of ``home`` that are favorites: those with a
    /// row of the home's name and the zone's name, exactly, that has no
    /// `deletedAt`.
    var favoriteZoneNames: Set<String> {
      guard showsStars else { return [] }
      return Set(favorites.wrappedValue.filter { $0.homeName == home.name }.map(\.zoneName))
    }

    /// Whether `zone` is a favorite.
    func isFavorite(_ zone: DashboardZone) -> Bool {
      favoriteZoneNames.contains(zone.name)
    }

    /// Sets the zones that the root applies writes to, here and in the open sheets.
    mutating func setApplyingZoneIDs(_ ids: Set<UUID>) {
      applyingZoneIDs = ids
      destination?.modify(\.cardSheet) { $0.setApplying(ids.contains($0.zone.id)) }
    }

    /// The home's id. When the root shows another home, `ifLet` sees a new
    /// identity and cancels the watches of the old one.
    var id: UUID { home.id }

    /// The rows of the zones: the favorites first, then the other zones,
    /// each in name order.
    var rows: [ZoneRow] {
      let favoriteNames = favoriteZoneNames
      let favorites = zones.filter { favoriteNames.contains($0.name) }
      let others = zones.filter { !favoriteNames.contains($0.name) }
      return (favorites + others).map { zone in
        ZoneRow(
          id: zone.id,
          name: zone.name,
          isExpanded: expandedZoneIDs.contains(zone.id),
          showsWarning: zone.showsWarning(values: values),
          cards: zone.cards.map { CardSummary($0.kind, zone: zone, values: values) },
          presetsMenu: showsPresets ? presetsMenu(of: zone) : nil,
          isFavorite: showsStars ? favoriteNames.contains(zone.name) : nil
        )
      }
    }

    /// The presets menu of `zone`: the presets that fit it, in name order.
    func presetsMenu(of zone: DashboardZone) -> PresetsMenu {
      PresetsMenu(
        zoneName: zone.name,
        presets: presets.wrappedValue.filter { $0.fits(zone) }.map {
          PresetsMenu.Item(id: $0.id, name: $0.name, symbol: $0.symbol)
        },
        isApplying: applyingZoneIDs.contains(zone.id)
      )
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
    /// The presets menu, or `nil` when the database did not open.
    var presetsMenu: PresetsMenu?
    /// Whether the star is filled, or `nil` when the database did not open
    /// and no star shows.
    var isFavorite: Bool?
  }

  /// A zone's presets menu, as the menu in the old `DashboardZoneRow`.
  struct PresetsMenu: Equatable {
    /// A preset that fits the zone.
    struct Item: Equatable, Identifiable {
      var id: Preset.ID
      var name: String
      var symbol: String
    }

    var zoneName: String
    /// The presets that fit the zone, in name order.
    var presets: [Item]
    /// Whether the root applies writes to the zone. The menu shows a
    /// `ProgressView` and is off while it does.
    var isApplying: Bool

    /// `bookmark.fill` when a preset fits the zone, else `bookmark`.
    var symbol: String {
      presets.isEmpty ? "bookmark" : "bookmark.fill"
    }

    /// "No presets fit <zone>", the menu's text when no preset fits.
    var noPresetsText: String {
      String(
        localized: "No presets fit \(zoneName)",
        bundle: .module,
        comment:
          "Comfort Zone: in a zone's presets menu, when no preset fits the zone. The value is the zone."
      )
    }

    /// What VoiceOver reads after "Presets": "Applying", the number of
    /// presets that fit, or ``noPresetsText``.
    var accessibilityValue: String {
      if isApplying {
        String(
          localized: "Applying",
          bundle: .module,
          comment:
            "Comfort Zone: what VoiceOver reads for a zone's presets menu while settings apply to the zone."
        )
      } else if presets.isEmpty {
        noPresetsText
      } else {
        String(
          localized: "\(presets.count) presets fit",
          bundle: .module,
          comment:
            "Comfort Zone: what VoiceOver reads for a zone's presets menu. The value is the number of presets that fit the zone."
        )
      }
    }
  }

  enum Action: ViewAction {
    case delegate(Delegate)
    case destination(PresentationAction<DashboardDestination.Action>)
    /// HomeKit gave a new version of the home.
    case homeUpdated(Home)
    /// A refresh ended, with each value that a read gave. A value that a
    /// watch changed while the reads ran is newer, and stays.
    case refreshFinished(CharacteristicValues)
    /// A watch gave a new value.
    case valueChanged(CharacteristicUpdate)
    case view(View)

    @CasePathable
    enum Delegate: Equatable {
      /// A sheet applies writes to the zone. The root runs them.
      case apply(zoneID: UUID, rooms: [RoomWrites])
      /// "Manage Presets…" in a presets menu. Manage Presets is a sheet of
      /// the root, so the root opens it.
      case managePresets
    }

    @CasePathable
    enum View: Equatable {
      /// The user tapped a card of an expanded zone.
      case cardTapped(zoneID: UUID, kind: CardKind)
      /// The user tapped an icon of a collapsed zone.
      case collapsedCardTapped(zoneID: UUID)
      /// "Manage Presets…" in a zone's presets menu.
      case managePresetsButtonTapped
      /// The user chose a preset in the zone's presets menu.
      case presetTapped(zoneID: UUID, presetID: Preset.ID)
      case refreshButtonTapped
      /// The star of a zone's row. It stars the zone, or removes the star
      /// when the star is filled.
      case starButtonTapped(zoneID: UUID)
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
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.homeKit) var homeKit
  @Dependency(\.keyValueStore) var keyValueStore
  @Dependency(\.date.now) var now
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .delegate:
        return .none

      case .destination(.presented(.cardSheet(.delegate(.apply(let zoneID, let rooms))))):
        // Apply closes the sheet that Configure opened, and the card's sheet under it.
        state.destination = nil
        return .send(.delegate(.apply(zoneID: zoneID, rooms: rooms)))

      case .destination:
        return .none

      case .homeUpdated(let home):
        let before = state.zones
        state.home = home
        state.zones = State.zones(in: home)
        return .merge(
          restartChangedWatches(before: before, state: &state),
          updateSheet(state: &state)
        )

      case .refreshFinished(let values):
        let changed = state.idsChangedDuringRefresh
        let kept = values.filter { !changed.contains($0.key) }
        state.values.merge(kept) { _, new in new }
        state.idsChangedDuringRefresh = []
        state.isRefreshing = false
        // Only the reads that the dashboard kept: a sheet that opened during
        // the refresh copied the newer values of the rows' watches.
        return sendToSheet(.refreshFinished(kept), state: state)

      case .valueChanged(let update):
        state.values[update.id] = update.value
        if state.isRefreshing {
          state.idsChangedDuringRefresh.insert(update.id)
        }
        return .none

      case .view(.cardTapped(let zoneID, let kind)):
        guard
          let zone = state.zones.first(where: { $0.id == zoneID }),
          zone.cards.contains(where: { $0.kind == kind })
        else { return .none }
        state.destination = .cardSheet(
          CardSheetFeature.State(
            kind: kind,
            zone: zone,
            values: state.values,
            isRefreshing: state.isRefreshing,
            isApplying: state.applyingZoneIDs.contains(zone.id)
          )
        )
        return .none

      case .view(.collapsedCardTapped(let zoneID)):
        guard !state.expandedZoneIDs.contains(zoneID) else { return .none }
        state.expandedZoneIDs.insert(zoneID)
        saveExpandedZones(state.expandedZoneIDs)
        return .none

      case .view(.managePresetsButtonTapped):
        guard state.showsPresets else { return .none }
        return .send(.delegate(.managePresets))

      case .view(.presetTapped(let zoneID, let presetID)):
        // The root runs the writes, as it runs those of a sheet.
        guard
          state.showsPresets,
          !state.applyingZoneIDs.contains(zoneID),
          let zone = state.zones.first(where: { $0.id == zoneID }),
          let preset = state.presets.wrappedValue.first(where: { $0.id == presetID }),
          let rooms = preset.writes(for: zone)
        else { return .none }
        return .send(.delegate(.apply(zoneID: zoneID, rooms: rooms)))

      case .view(.refreshButtonTapped):
        let ids = state.visibleCharacteristicIDs
        guard !state.isRefreshing, !ids.isEmpty else { return .none }
        state.isRefreshing = true
        return .merge(sendToSheet(.refreshStarted, state: state), refresh(ids))

      case .view(.starButtonTapped(let zoneID)):
        guard state.showsStars, let zone = state.zones.first(where: { $0.id == zoneID }) else {
          return .none
        }
        return toggleStar(of: zone.name, in: state.home.name, isFavorite: state.isFavorite(zone))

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
    .ifLet(\.$destination, action: \.destination) {
      DashboardDestination.body
    }
  }

  /// After a new version of the home, gives the open sheet its new zone, or
  /// closes it when its zone or its card is gone.
  private func updateSheet(state: inout State) -> Effect<Action> {
    guard case .cardSheet(let sheet) = state.destination else { return .none }
    guard
      let zone = state.zones.first(where: { $0.id == sheet.zone.id }),
      zone.cards.contains(where: { $0.kind == sheet.kind })
    else {
      state.destination = nil
      return .none
    }
    guard zone != sheet.zone else { return .none }
    // Sent, not reduced here, so that the sheet's watch runs inside `ifLet`,
    // which cancels it when the sheet closes.
    return .send(.destination(.presented(.cardSheet(.zoneUpdated(zone)))))
  }

  /// Sends `action` to the open card sheet, if there is one.
  private func sendToSheet(_ action: CardSheetFeature.Action, state: State) -> Effect<Action> {
    guard case .cardSheet = state.destination else { return .none }
    return .send(.destination(.presented(.cardSheet(action))))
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

  /// Stars the zone `zoneName` of the home `homeName`, or removes its star
  /// when it `isFavorite`, in one transaction. The dashboard's list of stars
  /// follows the database, so the row moves when the write ends.
  private func toggleStar(of zoneName: String, in homeName: String, isFavorite: Bool) -> Effect<Action> {
    let now = now
    return .run { [database, uuid] _ in
      try await database.write { db in
        if isFavorite {
          try FavoriteZone.removeStar(home: homeName, zone: zoneName, now: now, in: db)
        } else {
          try FavoriteZone.star(home: homeName, zone: zoneName, now: now, in: db) { uuid() }
        }
      }
    } catch: { [logger] error, _ in
      // Only the domain and the code: a database error's text can hold the names.
      logger.error(
        "Could not change a star: \(ComfortZoneSync.logDescription(of: error), privacy: .public)"
      )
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

extension FetchAll {
  /// A list that stays empty and reads no database, for a dashboard whose
  /// database did not open.
  ///
  /// `FetchAll()` of a table reads every row of `\.defaultDatabase`. Here the
  /// element is any type, so only the initializer that reads nothing applies.
  static var readingNothing: FetchAll {
    FetchAll(wrappedValue: [])
  }
}
