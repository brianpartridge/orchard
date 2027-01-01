import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import Testing

@testable import HomeKitBrowserApplet

@MainActor
@Suite
struct ChosenHomeTests {
  let keyValueStore = homeKitBrowserKeyValueStore()

  func makeStore(
    _ state: RootFeature.State = RootFeature.State()
  ) -> TestStoreOf<RootFeature> {
    TestStore(initialState: state) {
      RootFeature()
    } withDependencies: { [keyValueStore] in
      $0.keyValueStore = keyValueStore
    }
  }

  @Test
  func opensTheLastUsedHome() async throws {
    try keyValueStore.set(HomeSelectionJSON(homeID: TestHomes.birchID), forKey: "selection.v1")
    let store = makeStore()
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(isPrimary: true), TestHomes.birch()]
    )

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: TestHomes.birch())
    }

    #expect(store.state.content == .browser(TestHomes.birch()))
    #expect(savedHomeID(in: keyValueStore) == TestHomes.birchID)
  }

  @Test
  func opensThePrimaryHomeWithoutALastUsedHome() async {
    let store = makeStore()
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(), TestHomes.birch(isPrimary: true)]
    )

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: TestHomes.birch(isPrimary: true))
    }

    #expect(savedHomeID(in: keyValueStore) == TestHomes.birchID)
  }

  @Test
  func aLastUsedHomeThatIsGoneOpensThePrimary() async throws {
    try keyValueStore.set(HomeSelectionJSON(homeID: TestHomes.cedarID), forKey: "selection.v1")
    let store = makeStore()
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(), TestHomes.birch(isPrimary: true)]
    )

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: TestHomes.birch(isPrimary: true))
    }

    #expect(savedHomeID(in: keyValueStore) == TestHomes.birchID)
  }

  @Test
  func opensTheFirstHomeWithNoPrimary() async {
    let store = makeStore()
    let update = HomesUpdate(access: .authorized, homes: [TestHomes.maple(), TestHomes.birch()])

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.mapleID
      $0.browser = BrowserFeature.State(home: TestHomes.maple())
    }

    #expect(savedHomeID(in: keyValueStore) == TestHomes.mapleID)
  }

  @Test
  func choosingAHomeSavesIt() async {
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(isPrimary: true), TestHomes.birch()]
    )
    let store = makeStore(RootFeature.State(update: update, chosenHomeID: TestHomes.mapleID))

    await store.send(.view(.homeChosen(TestHomes.birchID))) {
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: TestHomes.birch())
    }

    #expect(store.state.content == .browser(TestHomes.birch()))
    #expect(savedHomeID(in: keyValueStore) == TestHomes.birchID)
  }

  @Test
  func aChosenHomeOpensAgainAfterARelaunch() async {
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(isPrimary: true), TestHomes.birch()]
    )
    let before = makeStore(RootFeature.State(update: update, chosenHomeID: TestHomes.mapleID))
    await before.send(.view(.homeChosen(TestHomes.birchID))) {
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: TestHomes.birch())
    }

    let after = makeStore()
    await after.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: TestHomes.birch())
    }
  }

  @Test
  func choosingAHomeThatIsGoneChangesNothing() async {
    let update = HomesUpdate(access: .authorized, homes: [TestHomes.maple(isPrimary: true)])
    let store = makeStore(RootFeature.State(update: update, chosenHomeID: TestHomes.mapleID))

    await store.send(.view(.homeChosen(TestHomes.cedarID)))

    #expect(savedHomeID(in: keyValueStore) == nil)
  }

  @Test
  func anUpdateKeepsTheChosenHome() async {
    let first = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(isPrimary: true), TestHomes.birch()]
    )
    // Nothing is saved, so only the home on screen can keep Birch.
    let store = makeStore(RootFeature.State(update: first, chosenHomeID: TestHomes.birchID))
    var renamed = TestHomes.birch()
    renamed.name = "Birch Lodge"
    let second = HomesUpdate(access: .authorized, homes: [TestHomes.maple(isPrimary: true), renamed])

    await store.send(.homesUpdated(second)) {
      $0.update = second
      $0.browser = BrowserFeature.State(home: renamed)
    }

    #expect(store.state.content == .browser(renamed))
    #expect(savedHomeID(in: keyValueStore) == nil)
  }

  @Test
  func aRemovedHomeChoosesAgain() async throws {
    let first = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(), TestHomes.birch(), TestHomes.cedar(isPrimary: true)]
    )
    let store = makeStore(RootFeature.State(update: first, chosenHomeID: TestHomes.birchID))
    try keyValueStore.set(HomeSelectionJSON(homeID: TestHomes.birchID), forKey: "selection.v1")
    let second = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(), TestHomes.cedar(isPrimary: true)]
    )

    await store.send(.homesUpdated(second)) {
      $0.update = second
      $0.chosenHomeID = TestHomes.cedarID
      $0.browser = BrowserFeature.State(home: TestHomes.cedar(isPrimary: true))
    }

    #expect(savedHomeID(in: keyValueStore) == TestHomes.cedarID)
  }

  @Test
  func noHomesKeepsTheLastUsedHome() async throws {
    let first = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(), TestHomes.birch(isPrimary: true)]
    )
    let store = makeStore(RootFeature.State(update: first, chosenHomeID: TestHomes.mapleID))
    try keyValueStore.set(HomeSelectionJSON(homeID: TestHomes.mapleID), forKey: "selection.v1")
    let denied = HomesUpdate(access: .denied, homes: [])

    await store.send(.homesUpdated(denied)) {
      $0.update = denied
      $0.chosenHomeID = nil
      $0.browser = nil
    }
    await store.send(.homesUpdated(first)) {
      $0.update = first
      $0.chosenHomeID = TestHomes.mapleID
      $0.browser = BrowserFeature.State(home: TestHomes.maple())
    }

    #expect(savedHomeID(in: keyValueStore) == TestHomes.mapleID)
  }

  @Test
  func anUndecodableSelectionOpensThePrimary() async throws {
    try keyValueStore.set("not a selection", forKey: "selection.v1")
    let store = makeStore()
    let update = HomesUpdate(
      access: .authorized,
      homes: [TestHomes.maple(), TestHomes.birch(isPrimary: true)]
    )

    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: TestHomes.birch(isPrimary: true))
    }

    #expect(savedHomeID(in: keyValueStore) == TestHomes.birchID)
    #expect(
      keyValueStore.value(forKey: "__quarantine.selection.v1.20261212T081000Z", default: String?.none)
        == "not a selection"
    )
  }

  @Test
  func theSelectionIsStoredAsTheHomesID() throws {
    let data = try JSONEncoder().encode(HomeSelection(homeID: TestHomes.mapleID))

    #expect(
      try JSONSerialization.jsonObject(with: data) as? [String: String]
        == ["homeID": "00000000-0000-0000-0000-000000000001"]
    )
  }
}
