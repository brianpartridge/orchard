import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import SQLiteData
import Testing

@testable import ComfortZoneApplet

/// The dashboard: the order of the zones, live values, expanded zones and
/// Refresh. The rules are *Dashboard* in `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct DashboardTests {
  typealias C = InventedHome.CharacteristicID
  typealias ZoneID = InventedHome.ZoneID

  let watches = FakeWatches()
  let keyValueStore = comfortZoneKeyValueStore()

  /// A dashboard of Willow House. `readValue` is not set unless a test gives
  /// it, so a read that a test does not expect fails it.
  func makeStore(
    _ state: DashboardFeature.State = DashboardFeature.State(home: InventedHome.home()),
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

  /// A dashboard of Willow House with the row of `zones` on screen, and no watch.
  func stateWithVisible(_ zones: Set<UUID>) -> DashboardFeature.State {
    var state = DashboardFeature.State(home: InventedHome.home())
    state.visibleZoneIDs = zones
    return state
  }

  /// What VoiceOver reads for the cards of the zone `id`, in the United States.
  func labels(of id: UUID, in state: DashboardFeature.State) -> [String] {
    let row = state.rows.first { $0.id == id }
    return row?.cards.map { $0.accessibilityLabel(locale: Locale(identifier: "en_US")) } ?? []
  }

  // MARK: The list

  @Test
  func zonesAreInNameOrder() {
    let state = DashboardFeature.State(home: InventedHome.home())

    #expect(state.zones.map(\.name) == ["Downstairs", "Entry", "Garden", "Upstairs"])
  }

  @Test
  func zonesWithOneNameAreInIDOrder() {
    var home = InventedHome.home()
    // Upstairs has a lower id than Garden.
    home.zones[1].name = "Garden"

    let state = DashboardFeature.State(home: home)

    #expect(state.zones.map(\.id) == [ZoneID.downstairs, ZoneID.entry, ZoneID.upstairs, ZoneID.garden])
  }

  @Test
  func aHomeWithNoCardShowsNothingToShow() {
    var home = InventedHome.home()
    home.zones = home.zones.filter { $0.id == ZoneID.attic }

    let state = DashboardFeature.State(home: home)

    #expect(state.rows.isEmpty)
  }

  @Test
  func eachCardHasAnAccessibilityLabel() {
    let state = DashboardFeature.State(home: InventedHome.home())

    #expect(labels(of: ZoneID.downstairs, in: state) == ["Climate, 66°F, Idle", "Lights, 1 of 2 on"])
    #expect(labels(of: ZoneID.garden, in: state) == ["Valves, 1 of 2 open"])
    #expect(labels(of: ZoneID.entry, in: state) == ["Locks, 1 of 2 unlocked"])
  }

  @Test
  func aClimateLabelHasTheTarget() {
    var state = DashboardFeature.State(home: InventedHome.home())
    state.values[C.loungeTargetHeatingCooling] = InventedHome.value(1)

    #expect(labels(of: ZoneID.downstairs, in: state).first == "Climate, 66°F, target 70°F, Ready to heat")
  }

  @Test
  func aLocksLabelSaysAllLocked() {
    var state = DashboardFeature.State(home: InventedHome.home())
    state.values[C.sideGateLockState] = InventedHome.value(1)

    #expect(labels(of: ZoneID.entry, in: state) == ["Locks, all locked"])
  }

  @Test
  func aLocksLabelCountsTheJammedLocks() {
    var state = DashboardFeature.State(home: InventedHome.home())
    state.values[C.sideGateLockState] = InventedHome.value(2)

    #expect(labels(of: ZoneID.entry, in: state) == ["Locks, all locked, 1 jammed"])
  }

  @Test
  func aCountWithNothingOnIsNotActive() throws {
    var state = DashboardFeature.State(home: InventedHome.home())
    let locale = Locale(identifier: "en_US")
    let open = try #require(state.rows.first { $0.id == ZoneID.garden }?.cards.first)
    state.values[C.dripValveActive] = InventedHome.value(0)
    let closed = try #require(state.rows.first { $0.id == ZoneID.garden }?.cards.first)

    #expect(open.lines(locale: locale).value == "1")
    #expect(open.lines(locale: locale).valueIsActive)
    #expect(closed.lines(locale: locale).value == "0")
    #expect(!closed.lines(locale: locale).valueIsActive)
  }

  @Test
  func aMixedZoneWarns() {
    var state = DashboardFeature.State(home: InventedHome.home())
    state.values[C.loungeCurrentHeatingCooling] = InventedHome.value(1)
    state.values[C.hallCurrentHeatingCooling] = InventedHome.value(2)

    #expect(state.rows.first { $0.id == ZoneID.downstairs }?.showsWarning == true)
    #expect(state.rows.first { $0.id == ZoneID.upstairs }?.showsWarning == false)
  }

  // MARK: Live values

  @Test
  func aRowThatAppearsWatchesItsZone() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()

    await store.send(.view(.zoneAppeared(ZoneID.garden))) {
      $0.visibleZoneIDs = [ZoneID.garden]
    }

    let call = try #require(await calls.next())
    #expect(call.ids == [C.dripValveActive, C.hoseValveActive])
    await store.send(.view(.zoneDisappeared(ZoneID.garden))) {
      $0.visibleZoneIDs = []
    }
  }

  @Test
  func aRowThatDisappearsStopsItsWatch() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.view(.zoneAppeared(ZoneID.garden))) {
      $0.visibleZoneIDs = [ZoneID.garden]
    }
    let call = try #require(await calls.next())

    await store.send(.view(.zoneDisappeared(ZoneID.garden))) {
      $0.visibleZoneIDs = []
    }

    var ended = call.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
  }

  @Test
  func aWatchedValueChangesTheCard() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.view(.zoneAppeared(ZoneID.garden))) {
      $0.visibleZoneIDs = [ZoneID.garden]
    }
    let call = try #require(await calls.next())

    call.continuation.yield(CharacteristicUpdate(id: C.hoseValveActive, value: InventedHome.value(1)))

    await store.receive(\.valueChanged) {
      $0.values[C.hoseValveActive] = InventedHome.value(1)
    }
    #expect(labels(of: ZoneID.garden, in: store.state) == ["Valves, 2 of 2 open"])
    await store.send(.view(.zoneDisappeared(ZoneID.garden))) {
      $0.visibleZoneIDs = []
    }
  }

  @Test
  func anUpdateWithNewIDsRestartsTheWatch() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.view(.zoneAppeared(ZoneID.garden))) {
      $0.visibleZoneIDs = [ZoneID.garden]
    }
    let first = try #require(await calls.next())
    // The hose valve was added to HomeKit again, so its characteristic has a new id.
    var home = InventedHome.home()
    let hose = try #require(home.accessories.firstIndex { $0.id == InventedHome.AccessoryID.hoseValve })
    home.accessories[hose].services[0].characteristics[0].id = UUID(1600)

    await store.send(.homeUpdated(home)) {
      $0.home = home
      $0.zones = DashboardFeature.State.zones(in: home)
    }

    var ended = first.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
    let second = try #require(await calls.next())
    #expect(second.ids == [C.dripValveActive, UUID(1600)])
    await store.send(.view(.zoneDisappeared(ZoneID.garden))) {
      $0.visibleZoneIDs = []
    }
  }

  @Test
  func anUpdateWithTheSameIDsKeepsTheWatch() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.view(.zoneAppeared(ZoneID.garden))) {
      $0.visibleZoneIDs = [ZoneID.garden]
    }
    let call = try #require(await calls.next())
    var home = InventedHome.home()
    home.name = "Willow Lodge"

    await store.send(.homeUpdated(home)) {
      $0.home = home
    }

    // A watch that started again would have ended this stream.
    call.continuation.yield(CharacteristicUpdate(id: C.dripValveActive, value: InventedHome.value(0)))
    await store.receive(\.valueChanged) {
      $0.values[C.dripValveActive] = InventedHome.value(0)
    }
    await store.send(.view(.zoneDisappeared(ZoneID.garden))) {
      $0.visibleZoneIDs = []
    }
  }

  @Test
  func aZoneOnScreenThatGoesStopsItsWatch() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.view(.zoneAppeared(ZoneID.garden))) {
      $0.visibleZoneIDs = [ZoneID.garden]
    }
    let call = try #require(await calls.next())
    var home = InventedHome.home()
    home.zones.removeAll { $0.id == ZoneID.garden }

    await store.send(.homeUpdated(home)) {
      $0.home = home
      $0.zones = DashboardFeature.State.zones(in: home)
      $0.visibleZoneIDs = []
    }

    var ended = call.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
  }

  @Test
  func choosingAnotherHomeStopsTheWatches() async throws {
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home(), TestHomes.alder()])
    let database = try migratedDatabase()
    let store = TestStore(
      initialState: RootFeature.State(databaseStatus: .open, update: update, chosenHomeID: InventedHome.id)
    ) {
      RootFeature()
    } withDependencies: { [watches, keyValueStore] in
      $0.defaultDatabase = database
      $0.homeKit.watch = watches.watch
      $0.keyValueStore = keyValueStore
    }
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.dashboard(.view(.zoneAppeared(ZoneID.garden)))) {
      $0.dashboard?.visibleZoneIDs = [ZoneID.garden]
    }
    let call = try #require(await calls.next())

    await store.send(.view(.homeChosen(TestHomes.alderID))) {
      $0.chosenHomeID = TestHomes.alderID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.alder(),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    var ended = call.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
  }

  // MARK: Expanded zones

  @Test
  func tappingAZoneExpandsIt() async {
    let store = makeStore()

    await store.send(.view(.zoneHeaderTapped(ZoneID.garden))) {
      $0.expandedZoneIDs = [ZoneID.garden]
    }

    #expect(store.state.rows.first { $0.id == ZoneID.garden }?.isExpanded == true)
  }

  @Test
  func tappingAnExpandedZoneCollapsesIt() async {
    let store = makeStore(DashboardFeature.State(home: InventedHome.home(), expandedZoneIDs: [ZoneID.garden]))

    await store.send(.view(.zoneHeaderTapped(ZoneID.garden))) {
      $0.expandedZoneIDs = []
    }

    #expect(savedExpandedZoneIDs(in: keyValueStore) == [])
  }

  @Test
  func tappingACollapsedIconExpandsTheZone() async {
    let store = makeStore()

    await store.send(.view(.collapsedCardTapped(zoneID: ZoneID.entry))) {
      $0.expandedZoneIDs = [ZoneID.entry]
    }

    #expect(savedExpandedZoneIDs(in: keyValueStore) == [ZoneID.entry])
  }

  @Test
  func expandingSavesTheZones() async {
    // A zone of another home stays expanded.
    let otherHomesZone = UUID(9001)
    let store = makeStore(
      DashboardFeature.State(home: InventedHome.home(), expandedZoneIDs: [otherHomesZone])
    )

    await store.send(.view(.zoneHeaderTapped(ZoneID.garden))) {
      $0.expandedZoneIDs = [otherHomesZone, ZoneID.garden]
    }
    await store.send(.view(.zoneHeaderTapped(ZoneID.entry))) {
      $0.expandedZoneIDs = [otherHomesZone, ZoneID.garden, ZoneID.entry]
    }

    #expect(savedExpandedZoneIDs(in: keyValueStore) == [otherHomesZone, ZoneID.garden, ZoneID.entry])
  }

  @Test
  func theExpandedZonesAreStoredAsTheirIDs() throws {
    let data = try JSONEncoder().encode(ExpandedZones([ZoneID.entry, ZoneID.garden]))

    #expect(
      try JSONSerialization.jsonObject(with: data) as? [String: [String]]
        == ["zoneIDs": ["00000000-0000-0000-0000-00000000044F", "00000000-0000-0000-0000-000000000450"]]
    )
  }

  @Test
  func theExpandedZonesOpenAgain() async throws {
    try keyValueStore.set(ExpandedZonesJSON(zoneIDs: [ZoneID.garden]), forKey: "expandedZones.v1")
    let database = try migratedDatabase()
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    } withDependencies: { [keyValueStore] in
      $0.defaultDatabase = database
      $0.keyValueStore = keyValueStore
    }
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home()])

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = InventedHome.id
      $0.dashboard = DashboardFeature.State(
        home: InventedHome.home(),
        expandedZoneIDs: [ZoneID.garden],
        presets: .noPresets,
        favorites: .noFavorites
      )
    }
  }

  @Test
  func anUndecodableValueStartsCollapsed() async throws {
    try keyValueStore.set("not zones", forKey: "expandedZones.v1")
    let database = try migratedDatabase()
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    } withDependencies: { [keyValueStore] in
      $0.defaultDatabase = database
      $0.keyValueStore = keyValueStore
    }
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home()])

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = InventedHome.id
      $0.dashboard = DashboardFeature.State(
        home: InventedHome.home(),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    #expect(
      keyValueStore.value(forKey: "__quarantine.expandedZones.v1.20261212T081000Z", default: String?.none)
        == "not zones"
    )
  }

  // MARK: Refresh

  @Test
  func refreshReadsEachValueOnScreen() async {
    let reads = LockIsolated<Set<UUID>>([])
    let store = makeStore(stateWithVisible([ZoneID.garden])) { id in
      reads.withValue { _ = $0.insert(id) }
      return InventedHome.value(id == C.dripValveActive ? 0 : 1)
    }

    await store.send(.view(.refreshButtonTapped)) {
      $0.isRefreshing = true
    }
    await store.receive(\.refreshFinished) {
      $0.values = [C.dripValveActive: InventedHome.value(0), C.hoseValveActive: InventedHome.value(1)]
      $0.isRefreshing = false
    }

    #expect(reads.value == [C.dripValveActive, C.hoseValveActive])
    #expect(labels(of: ZoneID.garden, in: store.state) == ["Valves, 1 of 2 open"])
  }

  @Test
  func aFailedReadKeepsTheOldValue() async {
    var state = stateWithVisible([ZoneID.garden])
    state.values[C.dripValveActive] = InventedHome.value(0)
    let store = makeStore(state) { id in
      guard id == C.hoseValveActive else { throw ReadFailure() }
      return InventedHome.value(1)
    }

    await store.send(.view(.refreshButtonTapped)) {
      $0.isRefreshing = true
    }
    await store.receive(\.refreshFinished) {
      $0.values[C.hoseValveActive] = InventedHome.value(1)
      $0.isRefreshing = false
    }

    #expect(store.state.values[C.dripValveActive] == InventedHome.value(0))
  }

  @Test
  func refreshIsOffWhileItRuns() async throws {
    let fake = FakeReads()
    let store = makeStore(stateWithVisible([ZoneID.garden]), readValue: fake.readValue)
    var reads = fake.reads.makeAsyncIterator()
    await store.send(.view(.refreshButtonTapped)) {
      $0.isRefreshing = true
    }
    let first = try #require(await reads.next())
    let second = try #require(await reads.next())
    #expect(
      [first.id, second.id].sorted { $0.uuidString < $1.uuidString } == [
        C.dripValveActive, C.hoseValveActive,
      ]
    )

    // A second read of either value would be an effect still running at the end.
    await store.send(.view(.refreshButtonTapped))

    first.answer.resume(returning: nil)
    second.answer.resume(returning: nil)
    await store.receive(\.refreshFinished) {
      $0.isRefreshing = false
    }
  }

  @Test
  func aValueThatChangesDuringARefreshKeepsTheNewerValue() async throws {
    let fake = FakeReads()
    let store = makeStore(stateWithVisible([ZoneID.garden]), readValue: fake.readValue)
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
    first.answer.resume(returning: InventedHome.value(0))
    second.answer.resume(returning: InventedHome.value(0))

    await store.receive(\.refreshFinished) {
      $0.values[C.dripValveActive] = InventedHome.value(0)
      $0.idsChangedDuringRefresh = []
      $0.isRefreshing = false
    }
    #expect(labels(of: ZoneID.garden, in: store.state) == ["Valves, 1 of 2 open"])
  }

  @Test
  func aValueThatChangesBeforeARefreshTakesTheRead() async {
    let store = makeStore(stateWithVisible([ZoneID.garden])) { _ in InventedHome.value(0) }

    await store.send(.valueChanged(CharacteristicUpdate(id: C.hoseValveActive, value: InventedHome.value(1))))
    {
      $0.values[C.hoseValveActive] = InventedHome.value(1)
    }
    await store.send(.view(.refreshButtonTapped)) {
      $0.isRefreshing = true
    }
    await store.receive(\.refreshFinished) {
      $0.values = [C.dripValveActive: InventedHome.value(0), C.hoseValveActive: InventedHome.value(0)]
      $0.isRefreshing = false
    }
  }

  @Test
  func refreshWithNoZoneOnScreenReadsNothing() async {
    // No `readValue`, so a read fails the test.
    let store = makeStore()

    await store.send(.view(.refreshButtonTapped))
  }
}
