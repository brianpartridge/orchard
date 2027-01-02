import ComposableArchitecture
import Foundation
import HomeKitClient
import Testing

@testable import HomeKitBrowserApplet

@MainActor
@Suite
struct SnapshotTests {
  let watches = FakeWatches()
  let pickedURL = URL(fileURLWithPath: "/Picked/Maple Snapshot.json")

  /// The root on the live invented home.
  func liveState() -> RootFeature.State {
    RootFeature.State(
      update: HomesUpdate(access: .authorized, homes: [InventedHome.home]),
      chosenHomeID: InventedHome.homeID
    )
  }

  /// The root on the live invented home, with the old app's file open.
  func snapshotState() throws -> RootFeature.State {
    var state = liveState()
    state.snapshot = RootFeature.OpenSnapshot(
      fileName: "Old.json",
      browser: BrowserFeature.State(home: try oldAppHome(), isLive: false)
    )
    return state
  }

  func oldAppHome() throws -> Home {
    try SnapshotConversion.home(from: Data(OldAppSnapshot.json.utf8))
  }

  func makeStore(
    _ state: RootFeature.State,
    read: @escaping @Sendable (URL) async throws -> Data = { _ in Data(OldAppSnapshot.json.utf8) }
  ) -> TestStoreOf<RootFeature> {
    TestStore(initialState: state) {
      RootFeature()
    } withDependencies: { [watches] in
      $0.date.now = OldAppSnapshot.capturedAt
      $0.timeZone = TimeZone(identifier: "UTC")!
      $0.homeKit.watch = watches.watch
      $0.keyValueStore = homeKitBrowserKeyValueStore()
      $0.snapshotFiles.appVersion = { OldAppSnapshot.appVersion }
      $0.snapshotFiles.read = read
    }
  }

  /// The bytes that an export of `home` with `values` writes.
  func exportedData(of home: Home, values: [UUID: CharacteristicValue] = [:]) throws -> Data {
    try HomeKitSnapshotEncoding.encoder.encode(
      SnapshotConversion.snapshot(
        of: home,
        values: values,
        capturedAt: OldAppSnapshot.capturedAt,
        appVersion: OldAppSnapshot.appVersion
      )
    )
  }

  @Test
  func exportMakesTheFileOfTheLiveHome() async throws {
    var state = liveState()
    let dimmed = CharacteristicValue(homeKitValue: 30)
    state.browser?.values[InventedHome.brightnessID] = dimmed
    #expect(state.canExport)
    let store = makeStore(state)

    await store.send(.view(.exportSnapshotButtonTapped)) {
      $0.export = SnapshotExport(
        fileName: "HomeKitSnapshot-Maple-House-2026-12-12-0810.json",
        document: SnapshotDocument(
          data: try exportedData(of: InventedHome.home, values: [InventedHome.brightnessID: dimmed])
        )
      )
    }
    #expect(store.state.isExporting)
    let file = try HomeKitSnapshotEncoding.decoder.decode(
      HomeKitSnapshot.self,
      from: try #require(store.state.export?.document.data)
    )
    let brightness = file.home.accessories
      .flatMap(\.services)
      .flatMap(\.characteristics)
      .first { $0.uniqueIdentifier == InventedHome.brightnessID.uuidString }
    #expect(brightness?.value == "30")

    await store.send(.view(.exportFinished(.success(pickedURL)))) {
      $0.export = nil
    }
  }

  @Test
  func exportWhileASnapshotIsOpenUsesTheLiveHome() async throws {
    let store = makeStore(try snapshotState())

    await store.send(.view(.exportSnapshotButtonTapped)) {
      $0.export = SnapshotExport(
        fileName: "HomeKitSnapshot-Maple-House-2026-12-12-0810.json",
        document: SnapshotDocument(data: try exportedData(of: InventedHome.home))
      )
    }
  }

  @Test
  func withNoLiveHomeThereIsNoExport() async {
    let state = RootFeature.State(update: HomesUpdate(access: .authorized, homes: []))
    #expect(state.canExport == false)
    let store = makeStore(state)

    await store.send(.view(.exportSnapshotButtonTapped))
  }

  @Test
  func openingShowsTheSnapshot() async throws {
    let reads = LockIsolated<[URL]>([])
    let store = makeStore(liveState()) { url in
      reads.withValue { $0.append(url) }
      return Data(OldAppSnapshot.json.utf8)
    }

    await store.send(.view(.openSnapshotButtonTapped)) {
      $0.isPickingSnapshot = true
    }
    await store.send(.view(.snapshotPickerPresented(false))) {
      $0.isPickingSnapshot = false
    }
    await store.send(.view(.snapshotPicked([pickedURL])))
    await store.receive(\.snapshotRead) {
      $0.snapshot = RootFeature.OpenSnapshot(
        fileName: "Maple Snapshot.json",
        browser: BrowserFeature.State(home: try oldAppHome(), isLive: false)
      )
    }

    #expect(reads.value == [pickedURL])
    #expect(store.state.snapshotBrowser?.home == (try oldAppHome()))
    #expect(store.state.content == .browser(InventedHome.home))
  }

  @Test
  func aSnapshotWatchesNothing() async throws {
    // No `watch` in these dependencies, so a call of it fails the test.
    let state = try snapshotState()
    let store = TestStore(initialState: state) {
      RootFeature()
    }

    await store.send(.snapshot(.view(.rowAppeared(ItemID.brightness))))
    await store.send(.snapshot(.view(.selectionChanged(ItemID.lightbulb)))) {
      $0.snapshotBrowser?.selection = ItemID.lightbulb
    }
    #expect(store.state.snapshotBrowser?.detailSections.isEmpty == false)
    let homeItem = try #require(store.state.snapshotBrowser?.homeItem)
    await store.send(.snapshot(.view(.searchQueryChanged("Brightness")))) {
      $0.snapshotBrowser?.searchQuery = "Brightness"
      $0.snapshotBrowser?.searchResults = TreeSearch.results(in: homeItem, matching: "Brightness")
    }
    #expect(store.state.snapshotBrowser?.searchResults.isEmpty == false)
  }

  @Test
  func returnToLiveClearsTheSelectionAndSearch() async throws {
    var state = liveState()
    let homeItem = try #require(state.browser?.homeItem)
    state.browser?.searchQuery = "Light"
    state.browser?.searchResults = TreeSearch.results(in: homeItem, matching: "Light")
    let store = makeStore(state)
    var calls = watches.calls.makeAsyncIterator()
    await store.send(.browser(.view(.selectionChanged(ItemID.lightbulb)))) {
      $0.browser?.selection = ItemID.lightbulb
    }
    let call = try #require(await calls.next())

    await store.send(.snapshotRead(Data(OldAppSnapshot.json.utf8), fileName: "Old.json")) {
      $0.snapshot = RootFeature.OpenSnapshot(
        fileName: "Old.json",
        browser: BrowserFeature.State(home: try oldAppHome(), isLive: false)
      )
      $0.browser?.selection = nil
      $0.browser?.searchQuery = ""
      $0.browser?.searchResults = []
    }
    await store.receive(\.browser.detailsWatchChanged)
    var ended = call.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)

    await store.send(.view(.returnToLiveButtonTapped)) {
      $0.snapshot = nil
    }
    #expect(store.state.browser == BrowserFeature.State(home: InventedHome.home))
  }

  @Test
  func aSecondSnapshotReplacesTheFirst() async throws {
    var state = try snapshotState()
    state.snapshotBrowser?.selection = ItemID.hallLight
    let store = makeStore(state)
    var second = InventedHome.home
    second.name = "Birch Cottage"

    await store.send(.snapshotRead(try exportedData(of: second), fileName: "Birch.json")) {
      $0.snapshot = RootFeature.OpenSnapshot(
        fileName: "Birch.json",
        browser: BrowserFeature.State(
          home: try SnapshotConversion.home(from: exportedData(of: second)),
          isLive: false
        )
      )
    }
    #expect(store.state.snapshotBrowser?.home.name == "Birch Cottage")
    #expect(store.state.snapshotBrowser?.selection == nil)
  }

  @Test
  func choosingAHomeKeepsTheSnapshot() async throws {
    let birch = TestHomes.birch()
    var state = try snapshotState()
    state.update = HomesUpdate(access: .authorized, homes: [InventedHome.home, birch])
    let store = makeStore(state)

    await store.send(.view(.homeChosen(TestHomes.birchID))) {
      $0.chosenHomeID = TestHomes.birchID
      $0.browser = BrowserFeature.State(home: birch)
    }
    #expect(store.state.snapshot?.fileName == "Old.json")
  }

  @Test
  func anUnreadableFileKeepsTheView() async throws {
    struct Unreadable: Error {}
    var state = liveState()
    state.browser?.selection = ItemID.hallLight
    let store = makeStore(state) { _ in throw Unreadable() }

    await store.send(.view(.snapshotPicked([pickedURL])))
    await store.receive(\.snapshotReadFailed) {
      $0.alert = .couldNotOpen(.unreadable)
    }
    await store.send(.alert(.dismiss)) {
      $0.alert = nil
    }

    await store.send(.view(.snapshotPickFailed)) {
      $0.alert = .couldNotOpen(.unreadable)
    }
    #expect(store.state.snapshot == nil)
    #expect(store.state.browser?.selection == ItemID.hallLight)
  }

  @Test
  func aFileThatIsNotASnapshotKeepsTheView() async throws {
    let before = try snapshotState()
    let store = makeStore(before) { _ in Data("Not a snapshot".utf8) }

    await store.send(.view(.snapshotPicked([pickedURL])))
    await store.receive(\.snapshotRead) {
      $0.alert = .couldNotOpen(.notASnapshot)
    }

    #expect(store.state.snapshot == before.snapshot)
  }

  @Test
  func theAlertsGiveTheirReasons() throws {
    let unreadable = AlertState<RootFeature.Action.Alert>.couldNotOpen(.unreadable)
    let notASnapshot = AlertState<RootFeature.Action.Alert>.couldNotOpen(.notASnapshot)
    let couldNotExport = AlertState<RootFeature.Action.Alert>.couldNotExport

    #expect(String(state: unreadable.title) == "Could Not Open the Snapshot")
    #expect(String(state: try #require(unreadable.message)) == "The file could not be read.")
    #expect(String(state: notASnapshot.title) == "Could Not Open the Snapshot")
    #expect(String(state: try #require(notASnapshot.message)) == "The file is not a HomeKit snapshot.")
    #expect(String(state: couldNotExport.title) == "Could Not Export the Snapshot")
    #expect(String(state: try #require(couldNotExport.message)) == "The file could not be saved.")
  }

  @Test
  func aFailedExportShowsItsAlert() async throws {
    var state = liveState()
    state.export = SnapshotExport(
      fileName: "HomeKitSnapshot-Maple-House-2026-12-12-0810.json",
      document: SnapshotDocument(data: try exportedData(of: InventedHome.home))
    )
    let store = makeStore(state)

    await store.send(.view(.exportFinished(.failure(CocoaError(.fileWriteNoPermission))))) {
      $0.export = nil
      $0.alert = .couldNotExport
    }
  }

  @Test
  func aCancelShowsNothing() async throws {
    var state = liveState()
    state.export = SnapshotExport(
      fileName: "HomeKitSnapshot-Maple-House-2026-12-12-0810.json",
      document: SnapshotDocument(data: try exportedData(of: InventedHome.home))
    )
    state.isPickingSnapshot = true
    let store = makeStore(state)

    await store.send(.view(.exportFinished(.failure(CocoaError(.userCancelled))))) {
      $0.export = nil
    }
    #expect(store.state.alert == nil)
    await store.send(.view(.exportSnapshotButtonTapped)) {
      $0.export = SnapshotExport(
        fileName: "HomeKitSnapshot-Maple-House-2026-12-12-0810.json",
        document: SnapshotDocument(data: try exportedData(of: InventedHome.home))
      )
    }
    await store.send(.view(.exportSheetPresented(false))) {
      $0.export = nil
    }
    await store.send(.view(.snapshotPickCancelled)) {
      $0.isPickingSnapshot = false
    }
    await store.send(.view(.snapshotPicked([])))
    #expect(store.state.alert == nil)
  }
}
