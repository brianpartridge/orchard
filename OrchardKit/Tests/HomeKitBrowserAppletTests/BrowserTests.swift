import ComposableArchitecture
import Foundation
import HomeKitClient
import Testing

@testable import HomeKitBrowserApplet

@MainActor
@Suite
struct BrowserTests {
  let watches = FakeWatches()

  func makeStore(
    _ state: BrowserFeature.State = BrowserFeature.State(home: InventedHome.home)
  ) -> TestStoreOf<BrowserFeature> {
    TestStore(initialState: state) {
      BrowserFeature()
    } withDependencies: { [watches] in
      $0.homeKit.watch = watches.watch
    }
  }

  @Test
  func aRowThatAppearsWatchesItsValue() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()

    await store.send(.view(.rowAppeared(ItemID.brightness)))

    let call = try #require(await calls.next())
    #expect(call.ids == [InventedHome.brightnessID])
    await store.send(.view(.rowDisappeared(ItemID.brightness)))
  }

  @Test
  func aRowThatDisappearsStopsItsWatch() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.view(.rowAppeared(ItemID.brightness)))
    let call = try #require(await calls.next())

    await store.send(.view(.rowDisappeared(ItemID.brightness)))

    var ended = call.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
  }

  @Test
  func aRowUnderTwoPathsHasItsOwnWatch() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.view(.rowAppeared(ItemID.brightness)))
    let first = try #require(await calls.next())
    await store.send(.view(.rowAppeared(ItemID.downstairsBrightness)))
    let second = try #require(await calls.next())
    #expect(first.ids == [InventedHome.brightnessID])
    #expect(second.ids == [InventedHome.brightnessID])

    await store.send(.view(.rowDisappeared(ItemID.brightness)))
    var ended = first.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)

    let dimmed = CharacteristicUpdate(
      id: InventedHome.brightnessID,
      value: CharacteristicValue(homeKitValue: 30)
    )
    second.continuation.yield(dimmed)
    await store.receive(\.valueChanged) {
      $0.values[InventedHome.brightnessID] = dimmed.value
    }
    await store.send(.view(.rowDisappeared(ItemID.downstairsBrightness)))
  }

  @Test
  func aWatchedValueChangesTheRow() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()
    let brightness = try #require(BrowserTree.item(withID: ItemID.brightness, in: store.state.items))
    #expect(store.state.valueText(of: brightness) == "80")
    await store.send(.view(.rowAppeared(ItemID.brightness)))
    let call = try #require(await calls.next())

    let dimmed = CharacteristicUpdate(
      id: InventedHome.brightnessID,
      value: CharacteristicValue(homeKitValue: 30)
    )
    call.continuation.yield(dimmed)

    await store.receive(\.valueChanged) {
      $0.values[InventedHome.brightnessID] = dimmed.value
    }
    #expect(store.state.valueText(of: brightness) == "30")
    await store.send(.view(.rowDisappeared(ItemID.brightness)))
  }

  @Test
  func aRowWithNoValueShowsADash() throws {
    let state = BrowserFeature.State(home: InventedHome.home)
    let lockState = try #require(BrowserTree.item(withID: ItemID.lockCurrentState, in: state.items))
    let hall = try #require(BrowserTree.item(withID: ItemID.hall, in: state.items))

    #expect(state.valueText(of: lockState) == "—")
    #expect(state.valueText(of: hall) == nil)
  }

  @Test
  func aRowThatIsNotACharacteristicWatchesNothing() async {
    // No override of `watch`, so a call of it fails the test.
    let store = TestStore(initialState: BrowserFeature.State(home: InventedHome.home)) {
      BrowserFeature()
    }

    await store.send(.view(.rowAppeared(ItemID.hallLight)))
  }

  @Test
  func aRowOfASnapshotWatchesNothing() async {
    let store = TestStore(initialState: BrowserFeature.State(home: InventedHome.home, isLive: false)) {
      BrowserFeature()
    }

    await store.send(.view(.rowAppeared(ItemID.brightness)))
  }

  @Test
  func selectingARowShowsItsItem() async {
    let store = makeStore()

    await store.send(.view(.selectionChanged(ItemID.hallLight))) {
      $0.selection = ItemID.hallLight
    }

    #expect(store.state.selectedItem?.name == "Hall Light")
    #expect(store.state.selectedItem?.kind == .accessory)
  }

  @Test
  func selectingACharacteristicWatchesIt() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()

    await store.send(.view(.selectionChanged(ItemID.brightness))) {
      $0.selection = ItemID.brightness
    }

    let call = try #require(await calls.next())
    #expect(call.ids == [InventedHome.brightnessID])
    let dimmed = CharacteristicUpdate(
      id: InventedHome.brightnessID,
      value: CharacteristicValue(homeKitValue: 30)
    )
    call.continuation.yield(dimmed)
    await store.receive(\.valueChanged) {
      $0.values[InventedHome.brightnessID] = dimmed.value
    }
    #expect(store.state.detailSections[1].rows[1] == DetailRow(.value, .text("30"), isSelectable: true))
    await store.send(.view(.selectionChanged(nil))) {
      $0.selection = nil
    }
  }

  @Test
  func selectingAServiceWatchesItsCharacteristics() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()

    await store.send(.view(.selectionChanged(ItemID.lightbulb))) {
      $0.selection = ItemID.lightbulb
    }

    let call = try #require(await calls.next())
    #expect(call.ids == [InventedHome.powerStateID, InventedHome.brightnessID])
    await store.send(.view(.selectionChanged(nil))) {
      $0.selection = nil
    }
  }

  @Test
  func aNewSelectionStopsTheOldWatch() async throws {
    let store = makeStore()
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.view(.selectionChanged(ItemID.brightness))) {
      $0.selection = ItemID.brightness
    }
    let first = try #require(await calls.next())

    await store.send(.view(.selectionChanged(ItemID.lightbulb))) {
      $0.selection = ItemID.lightbulb
    }

    var ended = first.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
    let second = try #require(await calls.next())
    #expect(second.ids == [InventedHome.powerStateID, InventedHome.brightnessID])
    await store.send(.view(.selectionChanged(ItemID.hallLight))) {
      $0.selection = ItemID.hallLight
    }
    var secondEnded = second.ended.makeAsyncIterator()
    #expect(await secondEnded.next() != nil)
  }

  @Test
  func aSelectionInASnapshotWatchesNothing() async {
    // No override of `watch`, so a call of it fails the test.
    let store = TestStore(initialState: BrowserFeature.State(home: InventedHome.home, isLive: false)) {
      BrowserFeature()
    }

    await store.send(.view(.selectionChanged(ItemID.brightness))) {
      $0.selection = ItemID.brightness
    }
  }

  @Test
  func aGoneSelectionStopsItsWatch() async throws {
    let first = HomesUpdate(access: .authorized, homes: [InventedHome.home])
    let store = TestStore(initialState: RootFeature.State(update: first, chosenHomeID: InventedHome.homeID)) {
      RootFeature()
    } withDependencies: { [watches] in
      $0.homeKit.watch = watches.watch
    }
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.browser(.view(.selectionChanged(ItemID.lockCurrentState)))) {
      $0.browser?.selection = ItemID.lockCurrentState
    }
    let call = try #require(await calls.next())
    var lockless = InventedHome.home
    lockless.rooms[1].accessoryIDs = [InventedHome.hallLightID]
    let second = HomesUpdate(access: .authorized, homes: [lockless])

    await store.send(.homesUpdated(second)) {
      $0.update = second
      $0.browser?.home = lockless
      $0.browser?.items = BrowserTree.items(for: lockless)
      $0.browser?.selection = nil
    }
    await store.receive(\.browser.detailsWatchChanged)

    var ended = call.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
  }

  @Test
  func aChangedServiceWatchesItsCharacteristicsAgain() async throws {
    let first = HomesUpdate(access: .authorized, homes: [InventedHome.home])
    let store = TestStore(initialState: RootFeature.State(update: first, chosenHomeID: InventedHome.homeID)) {
      RootFeature()
    } withDependencies: { [watches] in
      $0.homeKit.watch = watches.watch
    }
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.browser(.view(.selectionChanged(ItemID.lightbulb)))) {
      $0.browser?.selection = ItemID.lightbulb
    }
    let old = try #require(await calls.next())
    var dimmerless = InventedHome.home
    dimmerless.accessories[0].services[0].characteristics.removeLast()
    let second = HomesUpdate(access: .authorized, homes: [dimmerless])

    await store.send(.homesUpdated(second)) {
      $0.update = second
      $0.browser?.home = dimmerless
      $0.browser?.items = BrowserTree.items(for: dimmerless)
    }
    await store.receive(\.browser.detailsWatchChanged)

    var ended = old.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
    let new = try #require(await calls.next())
    #expect(new.ids == [InventedHome.powerStateID])
    await store.send(.browser(.view(.selectionChanged(nil)))) {
      $0.browser?.selection = nil
    }
  }

  @Test
  func aNewHomeKeepsTheSelection() async {
    let first = HomesUpdate(access: .authorized, homes: [InventedHome.home])
    var state = RootFeature.State(update: first, chosenHomeID: InventedHome.homeID)
    state.browser?.selection = ItemID.hallLight
    let store = TestStore(initialState: state) {
      RootFeature()
    }
    var renamed = InventedHome.home
    renamed.accessories[0].name = "Porch Light"
    let second = HomesUpdate(access: .authorized, homes: [renamed])

    await store.send(.homesUpdated(second)) {
      $0.update = second
      $0.browser?.home = renamed
      $0.browser?.items = BrowserTree.items(for: renamed)
    }

    #expect(store.state.browser?.selection == ItemID.hallLight)
    #expect(store.state.browser?.selectedItem?.name == "Porch Light")
  }

  @Test
  func aGoneItemClearsTheSelection() async {
    let first = HomesUpdate(access: .authorized, homes: [InventedHome.home])
    var state = RootFeature.State(update: first, chosenHomeID: InventedHome.homeID)
    state.browser?.selection = ItemID.frontDoorLock
    let store = TestStore(initialState: state) {
      RootFeature()
    }
    var lockless = InventedHome.home
    lockless.rooms[1].accessoryIDs = [InventedHome.hallLightID]
    let second = HomesUpdate(access: .authorized, homes: [lockless])

    await store.send(.homesUpdated(second)) {
      $0.update = second
      $0.browser?.home = lockless
      $0.browser?.items = BrowserTree.items(for: lockless)
      $0.browser?.selection = nil
    }
  }

  @Test
  func anEqualHomeKeepsTheTree() async {
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home])
    let store = TestStore(initialState: RootFeature.State(update: update, chosenHomeID: InventedHome.homeID))
    {
      RootFeature()
    }

    await store.send(.homesUpdated(update))
  }

  @Test
  func anotherHomeShowsItsOwnTree() async {
    let birch = TestHomes.birch()
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home, birch])
    var state = RootFeature.State(update: update, chosenHomeID: InventedHome.homeID)
    state.browser?.selection = ItemID.hallLight
    let store = TestStore(initialState: state) {
      RootFeature()
    } withDependencies: {
      $0.keyValueStore = homeKitBrowserKeyValueStore()
    }

    await store.send(.view(.homeChosen(TestHomes.birchID))) {
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: birch)
    }
  }

  @Test
  func anotherHomeStopsTheOldWatches() async throws {
    let birch = TestHomes.birch()
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home, birch])
    let store = TestStore(initialState: RootFeature.State(update: update, chosenHomeID: InventedHome.homeID))
    {
      RootFeature()
    } withDependencies: { [watches] in
      $0.homeKit.watch = watches.watch
      $0.keyValueStore = homeKitBrowserKeyValueStore()
    }
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.browser(.view(.rowAppeared(ItemID.brightness))))
    let call = try #require(await calls.next())

    await store.send(.view(.homeChosen(TestHomes.birchID))) {
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: birch)
    }

    var ended = call.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
  }

  @Test
  func typingShowsResults() async {
    let store = makeStore()
    #expect(store.state.isSearching == false)

    await store.send(.view(.searchQueryChanged("Study"))) {
      $0.searchQuery = "Study"
      $0.searchResults = [
        TreeSearchResult(id: ItemID.study, kind: .room, name: "Study", path: "Maple House"),
        TreeSearchResult(
          id: ItemID.studyThermostat,
          kind: .accessory,
          name: "Study Thermostat",
          path: "Maple House › Study"
        ),
        TreeSearchResult(
          id: ItemID.upstairsStudy,
          kind: .room,
          name: "Study",
          path: "Maple House › Upstairs"
        ),
        TreeSearchResult(
          id: ItemID.upstairsStudyThermostat,
          kind: .accessory,
          name: "Study Thermostat",
          path: "Maple House › Upstairs › Study"
        ),
      ]
    }

    #expect(store.state.isSearching)
  }

  @Test
  func aQueryOfSpacesShowsTheTree() async {
    let store = makeStore()

    await store.send(.view(.searchQueryChanged("   "))) {
      $0.searchQuery = "   "
    }

    #expect(store.state.isSearching == false)
    #expect(store.state.searchResults.isEmpty)
  }

  @Test
  func selectingAResultShowsItsDetails() async throws {
    var state = BrowserFeature.State(home: InventedHome.home)
    state.searchQuery = "Current Temperature"
    state.searchResults = TreeSearch.results(in: state.homeItem, matching: "Current Temperature")
    let store = makeStore(state)
    var calls = watches.calls.makeAsyncIterator()
    #expect(store.state.searchResults.map(\.id).contains(ItemID.upstairsCurrentTemperature))
    let treeItem = try #require(
      BrowserTree.item(withID: ItemID.upstairsCurrentTemperature, in: store.state.items)
    )

    await store.send(.view(.selectionChanged(ItemID.upstairsCurrentTemperature))) {
      $0.selection = ItemID.upstairsCurrentTemperature
    }

    #expect(store.state.selectedItem == treeItem)
    #expect(
      store.state.detailSections == NodeDetails.sections(for: treeItem, in: InventedHome.home, values: [:])
    )
    let call = try #require(await calls.next())
    #expect(call.ids == [InventedHome.currentTemperatureID])
    await store.send(.view(.selectionChanged(nil))) {
      $0.selection = nil
    }
  }

  @Test
  func selectingTheHomeShowsItsDetails() async {
    var state = BrowserFeature.State(home: InventedHome.home)
    state.searchQuery = "Maple"
    state.searchResults = TreeSearch.results(in: state.homeItem, matching: "Maple")
    let store = makeStore(state)

    await store.send(.view(.selectionChanged(ItemID.home))) {
      $0.selection = ItemID.home
    }

    #expect(store.state.selectedItem?.kind == .home)
    #expect(store.state.selectedItem?.name == "Maple House")
    #expect(store.state.detailSections.map(\.title) == [.identity, .home])
  }

  @Test
  func clearingTheQueryShowsTheTree() async {
    var state = BrowserFeature.State(home: InventedHome.home)
    state.searchQuery = "Study"
    state.searchResults = TreeSearch.results(in: state.homeItem, matching: "Study")
    state.selection = ItemID.studyThermostat
    let store = makeStore(state)

    await store.send(.view(.searchQueryChanged(""))) {
      $0.searchQuery = ""
      $0.searchResults = []
    }

    #expect(store.state.isSearching == false)
    #expect(store.state.selection == ItemID.studyThermostat)
  }

  @Test
  func aNewHomeMakesTheResultsAgain() async throws {
    let first = HomesUpdate(access: .authorized, homes: [InventedHome.home])
    var state = RootFeature.State(update: first, chosenHomeID: InventedHome.homeID)
    let homeItem = try #require(state.browser?.homeItem)
    state.browser?.searchQuery = "Light"
    state.browser?.searchResults = TreeSearch.results(in: homeItem, matching: "Light")
    #expect(state.browser?.searchResults.count == 4)
    let store = TestStore(initialState: state) {
      RootFeature()
    }
    var renamed = InventedHome.home
    renamed.accessories[0].name = "Porch Lamp"
    renamed.accessories[0].services[0].name = "Porch Lamp"
    let second = HomesUpdate(access: .authorized, homes: [renamed])

    await store.send(.homesUpdated(second)) {
      $0.update = second
      $0.browser?.home = renamed
      $0.browser?.items = BrowserTree.items(for: renamed)
      $0.browser?.searchResults = []
    }
  }
}

/// A fake `watch` that reports each call, with the stream that it gave.
struct FakeWatches: Sendable {
  /// One call of `watch`.
  struct Call: Sendable {
    let ids: Set<UUID>
    /// Sends a value to the caller.
    let continuation: AsyncStream<CharacteristicUpdate>.Continuation
    /// Gives one value when the caller stops reading.
    let ended: AsyncStream<Void>
  }

  let calls: AsyncStream<Call>
  let watch: @Sendable (Set<UUID>) -> AsyncStream<CharacteristicUpdate>

  init() {
    let (calls, newCall) = AsyncStream.makeStream(of: Call.self)
    self.calls = calls
    watch = { ids in
      let (updates, continuation) = AsyncStream.makeStream(of: CharacteristicUpdate.self)
      let (ended, end) = AsyncStream.makeStream(of: Void.self)
      continuation.onTermination = { _ in
        end.yield()
        end.finish()
      }
      newCall.yield(Call(ids: ids, continuation: continuation, ended: ended))
      return updates
    }
  }
}
