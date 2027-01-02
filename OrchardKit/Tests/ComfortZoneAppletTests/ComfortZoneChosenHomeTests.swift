import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import SQLiteData
import Testing

@testable import ComfortZoneApplet

/// Which home the root opens, and `selection.v1`. The rules are *Root* in
/// `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct ComfortZoneChosenHomeTests {
  let keyValueStore = comfortZoneKeyValueStore()
  /// The database of the presets that a new dashboard lists.
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  func makeStore(
    _ state: RootFeature.State = RootFeature.State(databaseStatus: .open)
  ) -> TestStoreOf<RootFeature> {
    TestStore(initialState: state) {
      RootFeature()
    } withDependencies: { [database, keyValueStore] in
      $0.defaultDatabase = database
      $0.keyValueStore = keyValueStore
    }
  }

  @Test
  func opensTheLastUsedHome() async throws {
    try keyValueStore.set(HomeSelectionJSON(homeID: TestHomes.alderID), forKey: "selection.v1")
    let store = makeStore()
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(isPrimary: true), TestHomes.alder()]
    )

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.alderID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.alder(),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    #expect(store.state.content == .dashboard(TestHomes.alder()))
    #expect(savedHomeID(in: keyValueStore) == TestHomes.alderID)
  }

  @Test
  func opensThePrimaryHomeWithoutALastUsedHome() async {
    let store = makeStore()
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(), TestHomes.alder(isPrimary: true)]
    )

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.alderID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.alder(isPrimary: true),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    #expect(store.state.content == .dashboard(TestHomes.alder(isPrimary: true)))
    #expect(savedHomeID(in: keyValueStore) == TestHomes.alderID)
  }

  @Test
  func aLastUsedHomeThatIsGoneOpensThePrimary() async throws {
    try keyValueStore.set(HomeSelectionJSON(homeID: TestHomes.rowanID), forKey: "selection.v1")
    let store = makeStore()
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(), TestHomes.alder(isPrimary: true)]
    )

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.alderID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.alder(isPrimary: true),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    #expect(savedHomeID(in: keyValueStore) == TestHomes.alderID)
  }

  @Test
  func opensTheFirstHomeWithNoPrimary() async {
    let store = makeStore()
    let update = HomesUpdate(access: .authorized, homes: [TestHomes.willow(), TestHomes.alder()])

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.willowID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.willow(),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    #expect(store.state.content == .dashboard(TestHomes.willow()))
    #expect(savedHomeID(in: keyValueStore) == TestHomes.willowID)
  }

  @Test
  func choosingAHomeSavesIt() async {
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(isPrimary: true), TestHomes.alder()]
    )
    let store = makeStore(
      RootFeature.State(databaseStatus: .open, update: update, chosenHomeID: TestHomes.willowID)
    )

    await store.send(.view(.homeChosen(TestHomes.alderID))) {
      $0.chosenHomeID = TestHomes.alderID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.alder(),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    #expect(store.state.content == .dashboard(TestHomes.alder()))
    #expect(savedHomeID(in: keyValueStore) == TestHomes.alderID)
  }

  @Test
  func aChosenHomeOpensAgainAfterARelaunch() async {
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(isPrimary: true), TestHomes.alder()]
    )
    let before = makeStore(
      RootFeature.State(databaseStatus: .open, update: update, chosenHomeID: TestHomes.willowID)
    )
    await before.send(.view(.homeChosen(TestHomes.alderID))) {
      $0.chosenHomeID = TestHomes.alderID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.alder(),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    let after = makeStore()
    await after.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.alderID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.alder(),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }
  }

  @Test
  func choosingAHomeThatIsGoneChangesNothing() async {
    let update = HomesUpdate(access: .authorized, homes: [TestHomes.willow(isPrimary: true)])
    let store = makeStore(
      RootFeature.State(databaseStatus: .open, update: update, chosenHomeID: TestHomes.willowID)
    )

    await store.send(.view(.homeChosen(TestHomes.rowanID)))

    #expect(savedHomeID(in: keyValueStore) == nil)
  }

  @Test
  func anUpdateKeepsTheChosenHome() async {
    let first = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(isPrimary: true), TestHomes.alder()]
    )
    // Nothing is saved, so only the home on screen can keep Alder.
    let store = makeStore(
      RootFeature.State(databaseStatus: .open, update: first, chosenHomeID: TestHomes.alderID)
    )
    var renamed = TestHomes.alder()
    renamed.name = "Alder Lodge"
    let second = HomesUpdate(access: .authorized, homes: [TestHomes.willow(isPrimary: true), renamed])

    await store.send(.homesUpdated(second)) {
      $0.update = second
    }
    await store.receive(\.dashboard.homeUpdated) {
      $0.dashboard?.home = renamed
    }

    #expect(store.state.content == .dashboard(renamed))
    #expect(savedHomeID(in: keyValueStore) == nil)
  }

  @Test
  func aRemovedHomeChoosesAgain() async throws {
    let first = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(), TestHomes.alder(), TestHomes.rowan(isPrimary: true)]
    )
    let store = makeStore(
      RootFeature.State(databaseStatus: .open, update: first, chosenHomeID: TestHomes.alderID)
    )
    try keyValueStore.set(HomeSelectionJSON(homeID: TestHomes.alderID), forKey: "selection.v1")
    let second = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(), TestHomes.rowan(isPrimary: true)]
    )

    await store.send(.homesUpdated(second)) {
      $0.update = second
      $0.chosenHomeID = TestHomes.rowanID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.rowan(isPrimary: true),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    #expect(store.state.content == .dashboard(TestHomes.rowan(isPrimary: true)))
    #expect(savedHomeID(in: keyValueStore) == TestHomes.rowanID)
  }

  @Test
  func noHomesKeepsTheLastUsedHome() async throws {
    let first = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(), TestHomes.alder(isPrimary: true)]
    )
    let store = makeStore(
      RootFeature.State(databaseStatus: .open, update: first, chosenHomeID: TestHomes.willowID)
    )
    try keyValueStore.set(HomeSelectionJSON(homeID: TestHomes.willowID), forKey: "selection.v1")
    let denied = HomesUpdate(access: .denied, homes: [])

    await store.send(.homesUpdated(denied)) {
      $0.update = denied
      $0.chosenHomeID = nil
      $0.dashboard = nil
    }
    await store.send(.homesUpdated(first)) {
      $0.update = first
      $0.chosenHomeID = TestHomes.willowID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.willow(),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    #expect(savedHomeID(in: keyValueStore) == TestHomes.willowID)
  }

  @Test
  func anUndecodableSelectionOpensThePrimary() async throws {
    try keyValueStore.set("not a selection", forKey: "selection.v1")
    let store = makeStore()
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.willow(), TestHomes.alder(isPrimary: true)]
    )

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.alderID
      $0.dashboard = DashboardFeature.State(
        home: TestHomes.alder(isPrimary: true),
        presets: .noPresets,
        favorites: .noFavorites
      )
    }

    #expect(store.state.content == .dashboard(TestHomes.alder(isPrimary: true)))
    #expect(savedHomeID(in: keyValueStore) == TestHomes.alderID)
    #expect(
      keyValueStore.value(forKey: "__quarantine.selection.v1.20261212T081000Z", default: String?.none)
        == "not a selection"
    )
  }

  @Test
  func theSelectionIsStoredAsTheHomesID() throws {
    let data = try JSONEncoder().encode(HomeSelection(homeID: TestHomes.willowID))

    #expect(
      try JSONSerialization.jsonObject(with: data) as? [String: String]
        == ["homeID": "00000000-0000-0000-0000-000000000001"]
    )
  }
}
