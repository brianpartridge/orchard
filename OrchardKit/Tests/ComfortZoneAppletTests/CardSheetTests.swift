import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import Testing

@testable import ComfortZoneApplet

/// The sheet of each card: opening it, its live values, and closing it. The
/// rules are *Sheets* in `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct CardSheetTests {
  typealias C = InventedHome.CharacteristicID
  typealias ZoneID = InventedHome.ZoneID

  let watches = FakeWatches()
  let keyValueStore = comfortZoneKeyValueStore()

  func makeStore(
    _ state: DashboardFeature.State = DashboardFeature.State(
      home: InventedHome.home(),
      expandedZoneIDs: [ZoneID.downstairs, ZoneID.garden]
    ),
    readValue: (@Sendable (UUID) async throws -> CharacteristicValue?)? = nil
  ) -> TestStoreOf<DashboardFeature> {
    TestStore(initialState: state) {
      DashboardFeature()
    } withDependencies: { [watches, keyValueStore] in
      $0.homeKit.watch = watches.watch
      if let readValue {
        $0.homeKit.readValue = readValue
      }
      $0.keyValueStore = keyValueStore
    }
  }

  /// A dashboard of Willow House with the sheet of `kind` of the zone `id` open.
  func stateWithSheet(_ kind: CardKind, of id: UUID) throws -> DashboardFeature.State {
    var state = DashboardFeature.State(home: InventedHome.home(), expandedZoneIDs: [id])
    state.destination = .cardSheet(
      CardSheetFeature.State(kind: kind, zone: try InventedHome.zone(id), values: [:])
    )
    return state
  }

  /// The display names in each section of the open sheet, by the section's title.
  func sections(in state: DashboardFeature.State) -> [String: [String]] {
    guard case .cardSheet(let sheet) = state.destination else { return [:] }
    return Dictionary(
      uniqueKeysWithValues: sheet.sections.map { ($0.kind.title, $0.rows.map(\.displayName)) }
    )
  }

  @Test
  func tappingACardOpensItsSheet() async throws {
    var state = DashboardFeature.State(home: InventedHome.home(), expandedZoneIDs: [ZoneID.downstairs])
    state.values[C.pantryLightPower] = InventedHome.value(1)
    let store = makeStore(state)

    await store.send(.view(.cardTapped(zoneID: ZoneID.downstairs, kind: .lights))) {
      $0.destination = .cardSheet(
        CardSheetFeature.State(
          kind: .lights,
          zone: try InventedHome.zone(ZoneID.downstairs),
          values: [C.pantryLightPower: InventedHome.value(1)]
        )
      )
    }

    guard case .cardSheet(let sheet) = store.state.destination else {
      Issue.record("No sheet")
      return
    }
    #expect(sheet.title == "Lights · Downstairs")
    #expect(sheet.summary.accessibilityLabel(locale: Locale(identifier: "en_US")) == "Lights, 2 of 2 on")
    #expect(sections(in: store.state) == ["On": ["Kitchen - Kitchen Light", "Kitchen - Pantry Light"]])
  }

  @Test
  func aCollapsedIconOpensNoSheet() async {
    let store = makeStore(DashboardFeature.State(home: InventedHome.home()))

    await store.send(.view(.collapsedCardTapped(zoneID: ZoneID.garden))) {
      $0.expandedZoneIDs = [ZoneID.garden]
    }

    #expect(store.state.destination == nil)
  }

  @Test
  func theSheetWatchesItsCard() async throws {
    let store = makeStore(try stateWithSheet(.valves, of: ZoneID.garden))
    var calls = watches.calls.makeAsyncIterator()

    await store.send(.destination(.presented(.cardSheet(.view(.task)))))

    let call = try #require(await calls.next())
    #expect(call.ids == [C.dripValveActive, C.hoseValveActive])
    call.continuation.yield(CharacteristicUpdate(id: C.hoseValveActive, value: InventedHome.value(1)))
    await store.receive(\.destination.cardSheet.valueChanged) {
      $0.destination?.modify(\.cardSheet) { $0.values[C.hoseValveActive] = InventedHome.value(1) }
    }
    #expect(sections(in: store.state) == ["Open": ["Shed - Drip Valve", "Shed - Hose Valve"]])
    await store.send(.destination(.dismiss)) {
      $0.destination = nil
    }
  }

  @Test
  func closingTheSheetStopsItsWatch() async throws {
    let store = makeStore(try stateWithSheet(.valves, of: ZoneID.garden))
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.destination(.presented(.cardSheet(.view(.task)))))
    let call = try #require(await calls.next())

    await store.send(.destination(.dismiss)) {
      $0.destination = nil
    }

    var ended = call.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
  }

  @Test
  func closingTheSheetKeepsTheRowsWatch() async throws {
    var state = try stateWithSheet(.valves, of: ZoneID.garden)
    state.visibleZoneIDs = [ZoneID.garden]
    let store = makeStore(state)
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.view(.zoneAppeared(ZoneID.garden)))
    let row = try #require(await calls.next())
    await store.send(.destination(.presented(.cardSheet(.view(.task)))))
    _ = try #require(await calls.next())

    await store.send(.destination(.dismiss)) {
      $0.destination = nil
    }

    // A row's watch that had ended would give no value.
    row.continuation.yield(CharacteristicUpdate(id: C.hoseValveActive, value: InventedHome.value(1)))
    await store.receive(\.valueChanged) {
      $0.values[C.hoseValveActive] = InventedHome.value(1)
    }
    await store.send(.view(.zoneDisappeared(ZoneID.garden))) {
      $0.visibleZoneIDs = []
    }
  }

  @Test
  func aValueMovesALightBetweenSections() async throws {
    let store = makeStore(try stateWithSheet(.lights, of: ZoneID.downstairs))
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.destination(.presented(.cardSheet(.view(.task)))))
    let call = try #require(await calls.next())
    #expect(call.ids == [C.kitchenLightPower, C.pantryLightPower])
    #expect(
      sections(in: store.state) == ["On": ["Kitchen - Kitchen Light"], "Off": ["Kitchen - Pantry Light"]]
    )

    call.continuation.yield(CharacteristicUpdate(id: C.kitchenLightPower, value: InventedHome.value(0)))

    await store.receive(\.destination.cardSheet.valueChanged) {
      $0.destination?.modify(\.cardSheet) { $0.values[C.kitchenLightPower] = InventedHome.value(0) }
    }
    #expect(sections(in: store.state) == ["Off": ["Kitchen - Kitchen Light", "Kitchen - Pantry Light"]])
    await store.send(.destination(.dismiss)) {
      $0.destination = nil
    }
  }

  @Test
  func doneClosesTheSheet() async throws {
    let store = makeStore(try stateWithSheet(.locks, of: ZoneID.entry))

    await store.send(.destination(.presented(.cardSheet(.view(.doneButtonTapped)))))

    await store.receive(\.destination.dismiss) {
      $0.destination = nil
    }
  }

  @Test
  func aSheetOpenedDuringARefreshGetsItsReads() async throws {
    let fake = FakeReads()
    var state = DashboardFeature.State(home: InventedHome.home(), expandedZoneIDs: [ZoneID.garden])
    state.visibleZoneIDs = [ZoneID.garden]
    state.values[C.hoseValveActive] = InventedHome.value(1)
    let store = makeStore(state, readValue: fake.readValue)
    var reads = fake.reads.makeAsyncIterator()
    await store.send(.view(.refreshButtonTapped)) {
      $0.isRefreshing = true
    }
    let first = try #require(await reads.next())
    let second = try #require(await reads.next())

    await store.send(.view(.cardTapped(zoneID: ZoneID.garden, kind: .valves))) {
      $0.destination = .cardSheet(
        CardSheetFeature.State(
          kind: .valves,
          zone: try InventedHome.zone(ZoneID.garden),
          values: [C.hoseValveActive: InventedHome.value(1)],
          isRefreshing: true
        )
      )
    }
    // The hose was closed before the refresh, and the row's watch missed it.
    first.answer.resume(returning: InventedHome.value(0))
    second.answer.resume(returning: InventedHome.value(0))

    await store.receive(\.refreshFinished) {
      $0.values = [C.dripValveActive: InventedHome.value(0), C.hoseValveActive: InventedHome.value(0)]
      $0.isRefreshing = false
    }
    await store.receive(\.destination.cardSheet.refreshFinished) {
      $0.destination?.modify(\.cardSheet) {
        $0.values = [C.dripValveActive: InventedHome.value(0), C.hoseValveActive: InventedHome.value(0)]
        $0.isRefreshing = false
      }
    }
    #expect(sections(in: store.state) == ["Closed": ["Shed - Drip Valve", "Shed - Hose Valve"]])
  }

  @Test
  func aSheetOpenedAfterARowsNewerValueKeepsIt() async throws {
    let fake = FakeReads()
    var state = DashboardFeature.State(home: InventedHome.home(), expandedZoneIDs: [ZoneID.garden])
    state.visibleZoneIDs = [ZoneID.garden]
    let store = makeStore(state, readValue: fake.readValue)
    var reads = fake.reads.makeAsyncIterator()
    await store.send(.view(.refreshButtonTapped)) {
      $0.isRefreshing = true
    }
    let first = try #require(await reads.next())
    let second = try #require(await reads.next())
    // The hose opens after its read started, so the read's answer is older.
    await store.send(.valueChanged(CharacteristicUpdate(id: C.hoseValveActive, value: InventedHome.value(1))))
    {
      $0.values[C.hoseValveActive] = InventedHome.value(1)
      $0.idsChangedDuringRefresh = [C.hoseValveActive]
    }

    await store.send(.view(.cardTapped(zoneID: ZoneID.garden, kind: .valves))) {
      $0.destination = .cardSheet(
        CardSheetFeature.State(
          kind: .valves,
          zone: try InventedHome.zone(ZoneID.garden),
          values: [C.hoseValveActive: InventedHome.value(1)],
          isRefreshing: true
        )
      )
    }
    first.answer.resume(returning: InventedHome.value(0))
    second.answer.resume(returning: InventedHome.value(0))

    await store.receive(\.refreshFinished) {
      $0.values[C.dripValveActive] = InventedHome.value(0)
      $0.idsChangedDuringRefresh = []
      $0.isRefreshing = false
    }
    await store.receive(\.destination.cardSheet.refreshFinished) {
      $0.destination?.modify(\.cardSheet) {
        $0.values[C.dripValveActive] = InventedHome.value(0)
        $0.isRefreshing = false
      }
    }
    #expect(sections(in: store.state) == ["Open": ["Shed - Hose Valve"], "Closed": ["Shed - Drip Valve"]])
  }

  @Test
  func aRefreshStartedWithASheetOpenReachesTheSheet() async throws {
    var state = try stateWithSheet(.valves, of: ZoneID.garden)
    state.visibleZoneIDs = [ZoneID.garden]
    let store = makeStore(state) { _ in InventedHome.value(1) }

    await store.send(.view(.refreshButtonTapped)) {
      $0.isRefreshing = true
    }

    await store.receive(\.destination.cardSheet.refreshStarted) {
      $0.destination?.modify(\.cardSheet) { $0.isRefreshing = true }
    }
    await store.receive(\.refreshFinished) {
      $0.values = [C.dripValveActive: InventedHome.value(1), C.hoseValveActive: InventedHome.value(1)]
      $0.isRefreshing = false
    }
    await store.receive(\.destination.cardSheet.refreshFinished) {
      $0.destination?.modify(\.cardSheet) {
        $0.values = [C.dripValveActive: InventedHome.value(1), C.hoseValveActive: InventedHome.value(1)]
        $0.isRefreshing = false
      }
    }
  }

  @Test
  func aValueTheSheetWatchesDuringARefreshKeepsTheNewerValue() async throws {
    var state = try stateWithSheet(.valves, of: ZoneID.garden)
    state.isRefreshing = true
    state.destination?.modify(\.cardSheet) { $0.isRefreshing = true }
    let store = makeStore(state)

    // The hose opens after its read started, so the read's answer is older.
    let update = CharacteristicUpdate(id: C.hoseValveActive, value: InventedHome.value(1))
    await store.send(.destination(.presented(.cardSheet(.valueChanged(update))))) {
      $0.destination?.modify(\.cardSheet) {
        $0.values[C.hoseValveActive] = InventedHome.value(1)
        $0.idsChangedDuringRefresh = [C.hoseValveActive]
      }
    }
    let reads = [C.dripValveActive: InventedHome.value(0), C.hoseValveActive: InventedHome.value(0)]
    await store.send(.refreshFinished(reads)) {
      $0.values = reads
      $0.isRefreshing = false
    }

    await store.receive(\.destination.cardSheet.refreshFinished) {
      $0.destination?.modify(\.cardSheet) {
        $0.values[C.dripValveActive] = InventedHome.value(0)
        $0.idsChangedDuringRefresh = []
        $0.isRefreshing = false
      }
    }
    #expect(sections(in: store.state) == ["Open": ["Shed - Hose Valve"], "Closed": ["Shed - Drip Valve"]])
  }

  @Test
  func anUpdateOfTheHomeGivesTheSheetItsZone() async throws {
    let store = makeStore(try stateWithSheet(.valves, of: ZoneID.garden))
    var home = InventedHome.home()
    home.zones[2].name = "Orchard"

    await store.send(.homeUpdated(home)) {
      $0.home = home
      $0.zones = DashboardFeature.State.zones(in: home)
    }

    await store.receive(\.destination.cardSheet.zoneUpdated) {
      $0.destination?.modify(\.cardSheet) { $0.zone.name = "Orchard" }
    }
    guard case .cardSheet(let sheet) = store.state.destination else {
      Issue.record("No sheet")
      return
    }
    #expect(sheet.title == "Valves · Orchard")
  }

  @Test
  func anUpdateWithNewIDsRestartsTheSheetsWatch() async throws {
    let store = makeStore(try stateWithSheet(.valves, of: ZoneID.garden))
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.destination(.presented(.cardSheet(.view(.task)))))
    let first = try #require(await calls.next())
    // The hose valve was added to HomeKit again, so its characteristic has a new id.
    var home = InventedHome.home()
    let hose = try #require(home.accessories.firstIndex { $0.id == InventedHome.AccessoryID.hoseValve })
    home.accessories[hose].services[0].characteristics[0].id = UUID(1600)
    let zone = try #require(DashboardZones.zones(in: home).first { $0.id == ZoneID.garden })

    await store.send(.homeUpdated(home)) {
      $0.home = home
      $0.zones = DashboardFeature.State.zones(in: home)
    }
    await store.receive(\.destination.cardSheet.zoneUpdated) {
      $0.destination?.modify(\.cardSheet) { $0.zone = zone }
    }

    var ended = first.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
    let second = try #require(await calls.next())
    #expect(second.ids == [C.dripValveActive, UUID(1600)])
    await store.send(.destination(.dismiss)) {
      $0.destination = nil
    }
  }

  @Test
  func tappingAMissingCardOpensNoSheet() async {
    let store = makeStore()

    // Entry has only locks.
    await store.send(.view(.cardTapped(zoneID: ZoneID.entry, kind: .lights)))
  }

  @Test
  func anUpdateThatLeavesTheZoneKeepsTheSheet() async throws {
    let store = makeStore(try stateWithSheet(.valves, of: ZoneID.garden))
    var home = InventedHome.home()
    home.zones[3].name = "Porch"

    // A `zoneUpdated` for the sheet would fail the exhaustive store.
    await store.send(.homeUpdated(home)) {
      $0.home = home
      $0.zones = DashboardFeature.State.zones(in: home)
    }
  }

  @Test
  func aSheetWhoseCardIsGoneCloses() async throws {
    let store = makeStore(try stateWithSheet(.lights, of: ZoneID.downstairs))
    var home = InventedHome.home()
    let kitchen = try #require(home.rooms.firstIndex { $0.id == InventedHome.RoomID.kitchen })
    home.rooms[kitchen].accessoryIDs = [InventedHome.AccessoryID.kitchenRadiator]

    await store.send(.homeUpdated(home)) {
      $0.home = home
      $0.zones = DashboardFeature.State.zones(in: home)
      $0.destination = nil
    }
  }

  @Test
  func aSheetWhoseZoneIsGoneCloses() async throws {
    let store = makeStore(try stateWithSheet(.valves, of: ZoneID.garden))
    var home = InventedHome.home()
    home.zones.removeAll { $0.id == ZoneID.garden }

    await store.send(.homeUpdated(home)) {
      $0.home = home
      $0.zones = DashboardFeature.State.zones(in: home)
      $0.destination = nil
    }
  }
}
