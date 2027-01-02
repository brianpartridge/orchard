import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import SQLiteData
import Testing

@testable import ComfortZoneApplet

/// The root runs each apply, and names the accessories that did not change.
/// The rules are *Applying* in `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct ApplyTests {
  typealias ZoneID = InventedHome.ZoneID

  let fake = FakeWrites()
  let keyValueStore = comfortZoneKeyValueStore()
  /// The database of the presets that a new dashboard lists.
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  func makeStore(
    _ state: RootFeature.State,
    write: (@Sendable (UUID, CharacteristicWrite) async throws -> Void)? = nil
  ) -> TestStoreOf<RootFeature> {
    TestStore(initialState: state) {
      RootFeature()
    } withDependencies: { [database, fake, keyValueStore] in
      $0.defaultDatabase = database
      $0.homeKitWriter.write = write ?? fake.write
      $0.keyValueStore = keyValueStore
      $0.locale = Locale(identifier: "en_US")
    }
  }

  /// The update with Willow House, the invented home, and Alder Cottage.
  static let update = HomesUpdate(access: .authorized, homes: [InventedHome.home(), TestHomes.alder()])

  /// Willow House on the dashboard, with the lights sheet of Downstairs open
  /// over its card's sheet, on On.
  func stateWithLightsSheet() throws -> RootFeature.State {
    var state = RootFeature.State(databaseStatus: .open, update: Self.update, chosenHomeID: InventedHome.id)
    let zone = try InventedHome.zone(ZoneID.downstairs)
    var cardSheet = CardSheetFeature.State(kind: .lights, zone: zone, values: [:])
    cardSheet.destination = .lights(LightsSheetFeature.State(zone: zone, isApplying: false))
    state.dashboard?.destination = .cardSheet(cardSheet)
    return state
  }

  /// `action` for the lights sheet over the card's sheet.
  func lights(_ action: LightsSheetFeature.Action.View) -> RootFeature.Action {
    .dashboard(.destination(.presented(.cardSheet(.destination(.presented(.lights(.view(action))))))))
  }

  /// Taps Apply in the lights sheet of Downstairs, and receives the writes in the root.
  func apply(in store: TestStoreOf<RootFeature>) async {
    await store.send(lights(.applyButtonTapped))
    await store.receive(\.dashboard.destination.cardSheet.destination.lights.delegate)
    await store.receive(\.dashboard.destination.cardSheet.delegate) {
      $0.dashboard?.destination = nil
    }
    await store.receive(\.dashboard.delegate) {
      $0.applyingZoneIDs = [ZoneID.downstairs]
      $0.dashboard?.setApplyingZoneIDs([ZoneID.downstairs])
    }
  }

  @Test
  func aFailureShowsTheAlert() async throws {
    let store = makeStore(try stateWithLightsSheet())
    var writes = fake.writes.makeAsyncIterator()
    await apply(in: store)

    // On writes the kitchen light's power and brightness, then the pantry light's power.
    try #require(await writes.next()).succeed()
    try #require(await writes.next()).fail()
    try #require(await writes.next()).fail()

    await store.receive(\.applyFinished) {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
      $0.alert = .accessoriesDidNotChange(names: "Kitchen - Kitchen Light and Kitchen - Pantry Light")
    }
    await store.send(.alert(.dismiss)) {
      $0.alert = nil
    }
  }

  @Test
  func theAlertWaitsForTheOpenSheetToClose() async throws {
    let store = makeStore(try stateWithLightsSheet())
    var writes = fake.writes.makeAsyncIterator()
    await apply(in: store)
    let first = try #require(await writes.next())
    let zone = try InventedHome.zone(ZoneID.entry)
    await store.send(.dashboard(.view(.cardTapped(zoneID: ZoneID.entry, kind: .locks)))) {
      $0.dashboard?.destination = .cardSheet(CardSheetFeature.State(kind: .locks, zone: zone, values: [:]))
    }
    first.succeed()
    try #require(await writes.next()).succeed()
    try #require(await writes.next()).fail()

    // A sheet over the root would hide the alert, so it waits.
    await store.receive(\.applyFinished) {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
      $0.waitingFailures = ApplyResult(failed: ["Kitchen - Pantry Light"])
    }

    await store.send(.dashboard(.destination(.dismiss))) {
      $0.dashboard?.destination = nil
      $0.alert = .accessoriesDidNotChange(names: "Kitchen - Pantry Light")
      $0.waitingFailures = .noFailure
    }
  }

  @Test
  func theAlertNamesEveryApplyThatEndedWhileASheetWasOpen() async throws {
    var state = RootFeature.State(databaseStatus: .open, update: Self.update, chosenHomeID: InventedHome.id)
    let zone = try InventedHome.zone(ZoneID.entry)
    state.dashboard?.destination = .cardSheet(CardSheetFeature.State(kind: .locks, zone: zone, values: [:]))
    state.applyingZoneIDs = [ZoneID.downstairs, ZoneID.upstairs]
    state.dashboard?.setApplyingZoneIDs([ZoneID.downstairs, ZoneID.upstairs])
    let store = makeStore(state)

    let first = ApplyResult(failed: ["Kitchen - Pantry Light", "Porch - Lamp"])
    await store.send(.applyFinished(zoneID: ZoneID.downstairs, first)) {
      $0.applyingZoneIDs = [ZoneID.upstairs]
      $0.dashboard?.setApplyingZoneIDs([ZoneID.upstairs])
      $0.waitingFailures = ApplyResult(failed: ["Kitchen - Pantry Light", "Porch - Lamp"])
    }
    // The second apply names an accessory that comes first, and one that the first apply named.
    let second = ApplyResult(failed: ["Bedroom - Bedside Lamp", "Kitchen - Pantry Light"])
    await store.send(.applyFinished(zoneID: ZoneID.upstairs, second)) {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
      $0.waitingFailures = ApplyResult(
        failed: ["Bedroom - Bedside Lamp", "Kitchen - Pantry Light", "Porch - Lamp"]
      )
    }

    await store.send(.dashboard(.destination(.dismiss))) {
      $0.dashboard?.destination = nil
      $0.alert = .accessoriesDidNotChange(
        names: "Bedroom - Bedside Lamp, Kitchen - Pantry Light, and Porch - Lamp"
      )
      $0.waitingFailures = .noFailure
    }
  }

  @Test
  func aSecondFailureWaitsForTheOpenAlert() async throws {
    var state = RootFeature.State(databaseStatus: .open, update: Self.update, chosenHomeID: InventedHome.id)
    state.alert = .accessoriesDidNotChange(names: "Kitchen - Pantry Light")
    state.applyingZoneIDs = [ZoneID.upstairs]
    state.dashboard?.setApplyingZoneIDs([ZoneID.upstairs])
    let store = makeStore(state)

    await store.send(.applyFinished(zoneID: ZoneID.upstairs, ApplyResult(failed: ["Bedroom - Bedside Lamp"])))
    {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
      $0.waitingFailures = ApplyResult(failed: ["Bedroom - Bedside Lamp"])
    }

    await store.send(.alert(.dismiss)) {
      $0.alert = .accessoriesDidNotChange(names: "Bedroom - Bedside Lamp")
      $0.waitingFailures = .noFailure
    }
  }

  @Test
  func theAlertNamesEachAccessory() {
    let alert = AlertState<RootFeature.Action.Alert>.accessoriesDidNotChange(names: "Kitchen - Pantry Light")

    #expect(String(state: alert.title) == "Some Accessories Did Not Change")
    #expect(alert.message.map { String(state: $0) } == "These did not answer: Kitchen - Pantry Light.")
  }

  @Test
  func noFailureShowsNothing() async throws {
    let store = makeStore(try stateWithLightsSheet()) { _, _ in }
    await apply(in: store)

    await store.receive(\.applyFinished) {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
    }
  }

  @Test
  func closingTheSheetKeepsTheApply() async throws {
    let store = makeStore(try stateWithLightsSheet())
    var writes = fake.writes.makeAsyncIterator()
    await apply(in: store)
    let first = try #require(await writes.next())
    let zone = try InventedHome.zone(ZoneID.downstairs)
    await store.send(.dashboard(.view(.cardTapped(zoneID: ZoneID.downstairs, kind: .lights)))) {
      $0.dashboard?.destination = .cardSheet(
        CardSheetFeature.State(kind: .lights, zone: zone, values: [:], isApplying: true)
      )
    }

    await store.send(.dashboard(.destination(.dismiss))) {
      $0.dashboard?.destination = nil
    }

    first.succeed()
    try #require(await writes.next()).succeed()
    try #require(await writes.next()).succeed()
    await store.receive(\.applyFinished) {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
    }
  }

  @Test
  func choosingAnotherHomeKeepsTheApply() async throws {
    let store = makeStore(try stateWithLightsSheet())
    var writes = fake.writes.makeAsyncIterator()
    await apply(in: store)
    let first = try #require(await writes.next())

    await store.send(.view(.homeChosen(TestHomes.alderID))) {
      $0.chosenHomeID = TestHomes.alderID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.alder(),
        applyingZoneIDs: [ZoneID.downstairs],
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    first.succeed()
    try #require(await writes.next()).succeed()
    try #require(await writes.next()).succeed()
    await store.receive(\.applyFinished) {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
    }
  }

  @Test
  func anUpdateOfTheHomeKeepsTheApply() async throws {
    let store = makeStore(try stateWithLightsSheet())
    var writes = fake.writes.makeAsyncIterator()
    await apply(in: store)
    let first = try #require(await writes.next())
    var home = InventedHome.home()
    home.name = "Willow Farm"
    let update = HomesUpdate(access: .authorized, homes: [home, TestHomes.alder()])

    await store.send(.homesUpdated(update)) {
      $0.update = update
    }
    await store.receive(\.dashboard.homeUpdated) {
      $0.dashboard?.home = home
    }

    first.succeed()
    try #require(await writes.next()).succeed()
    try #require(await writes.next()).succeed()
    await store.receive(\.applyFinished) {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
    }
  }

  @Test
  func aZoneThatAppliesTurnsApplyOff() async throws {
    let store = makeStore(try stateWithLightsSheet())
    var writes = fake.writes.makeAsyncIterator()
    await apply(in: store)
    let first = try #require(await writes.next())
    let zone = try InventedHome.zone(ZoneID.downstairs)
    await store.send(.dashboard(.view(.cardTapped(zoneID: ZoneID.downstairs, kind: .lights)))) {
      $0.dashboard?.destination = .cardSheet(
        CardSheetFeature.State(kind: .lights, zone: zone, values: [:], isApplying: true)
      )
    }
    await store.send(.dashboard(.destination(.presented(.cardSheet(.view(.configureButtonTapped)))))) {
      $0.dashboard?.destination?.modify(\.cardSheet) {
        $0.destination = .lights(LightsSheetFeature.State(zone: zone, isApplying: true))
      }
    }
    #expect(lightsSheet(in: store.state)?.canApply == false)

    // A second apply to the zone would fail the exhaustive store.
    await store.send(lights(.applyButtonTapped))

    first.succeed()
    try #require(await writes.next()).succeed()
    try #require(await writes.next()).succeed()
    await store.receive(\.applyFinished) {
      $0.applyingZoneIDs = []
      // Also turns Apply on again in the open sheets.
      $0.dashboard?.setApplyingZoneIDs([])
    }
    #expect(lightsSheet(in: store.state)?.canApply == true)
  }

  @Test
  func theRootStartsNoSecondApplyToAZoneThatApplies() async throws {
    let store = makeStore(try stateWithLightsSheet())
    var writes = fake.writes.makeAsyncIterator()
    await apply(in: store)
    let first = try #require(await writes.next())
    let rooms = LightsPlan.writes(
      for: LightsSetting(mode: .off),
      lights: LightsPlan.lights(in: try InventedHome.zone(ZoneID.downstairs))
    )

    // A second apply would start an effect that the exhaustive store sees
    // still running, or an `applyFinished` that it did not receive.
    await store.send(.dashboard(.delegate(.apply(zoneID: ZoneID.downstairs, rooms: rooms))))

    first.succeed()
    try #require(await writes.next()).succeed()
    try #require(await writes.next()).succeed()
    await store.receive(\.applyFinished) {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
    }
    // The three writes of On, and none of Off.
    #expect(fake.startedIDs.value.count == 3)
  }

  /// The lights sheet over the card's sheet of `state`, if it is open.
  func lightsSheet(in state: RootFeature.State) -> LightsSheetFeature.State? {
    guard
      case .cardSheet(let cardSheet) = state.dashboard?.destination,
      case .lights(let sheet) = cardSheet.destination
    else { return nil }
    return sheet
  }
}
