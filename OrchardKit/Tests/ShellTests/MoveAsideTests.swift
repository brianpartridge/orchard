import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import SwiftUI
import Testing

@testable import Shell

@MainActor
@Suite struct MoveAsideTests {
  let roots = StorageRoots.testValue
  let log = HostLog()

  var paths: AppletPaths { AppletPaths(id: "garden", roots: roots) }
  /// Where the move aside at `exportedAt` puts the data.
  var entry: URL { paths.quarantine.appending(component: "20261212T081000Z", directoryHint: .isDirectory) }

  let garden = DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .bytes(1))

  /// A host with one applet, `garden`, that records each time it is prepared.
  func makeHost() -> AppletHost {
    withDependencies {
      $0.storageRoots = roots
      // The applet's atomic file writes name their temporary files with it.
      $0.uuid = .incrementing
      $0.hostLog = log
    } operation: {
      AppletHost { [AnyApplet(NotifyingGardenApplet.self)] }
    }
  }

  func makeStore(host: AppletHost) -> TestStoreOf<DataFeature> {
    TestStore(initialState: DataFeature.State(rows: [garden])) {
      DataFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.storageRoots = roots
      $0.date.now = exportedAt
      $0.uuid = .incrementing
    }
  }

  /// Keeps a file, two settings and a notification in `garden`, as the applet would.
  func keepData(in host: AppletHost) async throws {
    try await host.withScope(of: "garden") {
      @Dependency(\.appletFiles) var files
      @Dependency(\.keyValueStore) var store
      @Dependency(\.notifications) var notifications
      @Shared(.appStorage("colour")) var colour = ""
      try files.write(Data("seeds".utf8), to: "garden.sqlite")
      try store.set(7, forKey: "count.v1")
      $colour.withLock { $0 = "green" }
      try await notifications.schedule(
        AppletNotification(
          id: "water",
          title: "Water the garden",
          body: "",
          dateComponents: DateComponents(year: 2026, month: 12, day: 13, hour: 8),
          link: URL(string: "orchard://garden")!
        )
      )
    }
  }

  /// Confirms the move aside of `garden`, and waits for the lists to load again.
  func moveAside(with store: TestStoreOf<DataFeature>) async throws {
    await store.send(.view(.moveAsideTapped("garden"))) {
      $0.alert = DataFeature.moveAsideAlert(for: garden)
    }
    await store.send(.alert(.presented(.moveAsideConfirmed("garden")))) {
      $0.alert = nil
      $0.rows[id: "garden"]?.isMovingAside = true
    }
    await store.receive(\.movedAside) {
      $0.rows[id: "garden"]?.isMovingAside = false
      $0.loads = 1
    }
    let entries = try QuarantineInventory(roots: roots).entries()
    await store.receive(\.rowsLoaded) {
      $0.rows = [DataRow(id: "garden", displayName: "Garden", symbol: "leaf")]
      $0.entries = IdentifiedArray(
        uniqueElements: entries.map { QuarantineRow(entry: $0, displayName: "Garden", symbol: "leaf") }
      )
    }
  }

  @Test func needsAConfirmation() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    let before = try sandboxState(at: paths.sandbox)
    let store = makeStore(host: makeHost())

    await store.send(.view(.moveAsideTapped("garden"))) {
      $0.alert = DataFeature.moveAsideAlert(for: garden)
    }
    await store.send(.alert(.dismiss)) {
      $0.alert = nil
    }

    #expect(try sandboxState(at: paths.sandbox) == before)
    #expect(!FileManager.default.fileExists(atPath: paths.quarantine.path(percentEncoded: false)))
  }

  @Test func movesTheDirectoryAndTheSettings() async throws {
    let host = makeHost()
    try await keepData(in: host)
    let store = makeStore(host: host)

    try await moveAside(with: store)

    #expect(!FileManager.default.fileExists(atPath: paths.sandbox.path(percentEncoded: false)))
    #expect(try Data(contentsOf: entry.appending(components: "data", "garden.sqlite")) == Data("seeds".utf8))
    #expect(
      try QuarantineRecord(entry: entry)
        == QuarantineRecord(
          applet: "garden",
          reason: "Moved aside in Settings.",
          movedAt: exportedAt,
          item: nil
        )
    )
    let settings = try PropertyListSerialization.propertyList(
      from: Data(contentsOf: entry.appending(component: "settings.plist")),
      format: nil
    )
    #expect(settings as? NSDictionary == ["colour": "green", "count.v1": Data("7".utf8)])
    #expect(store.state.entries.map(\.reason) == ["Moved aside in Settings."])
  }

  @Test func resetsTheOpenAppletFirst() async throws {
    let host = makeHost()
    try host.open("garden")
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    let store = makeStore(host: host)

    try await moveAside(with: store)

    // The session ended, and the scope went with it: the next open prepares again.
    #expect(host.view(for: "garden") == nil)
    try host.open("garden")
    #expect(log.events == ["prepare garden", "prepare garden"])
  }

  @Test func theAppletStartsEmpty() async throws {
    let host = makeHost()
    try await keepData(in: host)
    let pendingBefore = try await host.withScope(of: "garden") {
      @Dependency(\.notifications) var notifications
      return try await notifications.pending()
    }
    #expect(pendingBefore.map(\.id) == ["water"])
    let store = makeStore(host: host)

    try await moveAside(with: store)

    let (files, count, colour, pending) = try await host.withScope(of: "garden") {
      @Dependency(\.appletFiles) var files
      @Dependency(\.keyValueStore) var store
      @Dependency(\.notifications) var notifications
      @Shared(.appStorage("colour")) var colour = ""
      return (
        try files.list(""),
        store.value(forKey: "count.v1", default: 0),
        colour,
        try await notifications.pending()
      )
    }
    #expect(files.isEmpty)
    #expect(count == 0)
    #expect(colour == "")
    #expect(pending.isEmpty)
  }

  @Test func busyBackgroundWorkStopsTheMove() async throws {
    let host = makeHost()
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    let (started, startedContinuation) = AsyncStream<Void>.makeStream()
    let (release, releaseContinuation) = AsyncStream<Void>.makeStream()
    let work = Task {
      defer { startedContinuation.finish() }
      try await host.withScope(of: "garden") {
        startedContinuation.yield()
        for await _ in release { break }
      }
    }
    for await _ in started { break }
    let before = try sandboxState(at: paths.sandbox)
    let store = makeStore(host: host)

    await store.send(.view(.moveAsideTapped("garden"))) {
      $0.alert = DataFeature.moveAsideAlert(for: garden)
    }
    await store.send(.alert(.presented(.moveAsideConfirmed("garden")))) {
      $0.alert = nil
      $0.rows[id: "garden"]?.isMovingAside = true
    }
    await store.receive(\.moveAsideFailed) {
      $0.rows[id: "garden"]?.isMovingAside = false
      $0.alert = MoveAsideFailure.busy.alert
    }

    #expect(try sandboxState(at: paths.sandbox) == before)
    #expect(!FileManager.default.fileExists(atPath: paths.quarantine.path(percentEncoded: false)))
    releaseContinuation.yield()
    try await work.value
  }

  @Test func loadingAgainKeepsAMoveRunning() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    var moving = garden
    moving.isMovingAside = true
    let store = TestStore(initialState: DataFeature.State(rows: [moving])) {
      DataFeature()
    } withDependencies: {
      $0.appletHost = makeHost()
      $0.storageRoots = roots
    }

    // As when another applet's move aside ends and the lists load again.
    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows[id: "garden"]?.size = .bytes(5)
    }
    // The move still runs, so neither action may start on this sandbox.
    await store.send(.view(.exportTapped("garden")))
    await store.send(.view(.moveAsideTapped("garden")))
  }

  @Test func anOlderLoadCannotBringBackMovedData() async {
    // The load that `movedAside` started is the second; the first read the
    // lists before the move and ends late.
    let store = TestStore(
      initialState: DataFeature.State(
        rows: [DataRow(id: "garden", displayName: "Garden", symbol: "leaf")],
        loads: 2
      )
    ) {
      DataFeature()
    } withDependencies: {
      $0.appletHost = makeHost()
      $0.storageRoots = roots
    }

    await store.send(.rowsLoaded([garden], entries: [], load: 1))
  }

  @Test func aSyncingAppletSaysWhatComesBack() async {
    let herbs = DataRow(
      id: "herbs",
      displayName: "Herbs",
      symbol: "camera.macro",
      cloudCopyNote: "Your herbs come back from iCloud.",
      size: .bytes(1)
    )
    let store = TestStore(initialState: DataFeature.State(rows: [herbs])) {
      DataFeature()
    }

    await store.send(.view(.moveAsideTapped("herbs"))) {
      $0.alert = DataFeature.moveAsideAlert(for: herbs)
    }

    #expect(
      store.state.alert?.message.map { String(state: $0) }
        == "All of its data and settings move to the quarantine in Settings, Data, where you can still export them. This resets only the copy on this device, and Herbs starts empty. Your herbs come back from iCloud."
    )
  }

  @Test func anAppletThatDoesNotSyncKeepsItsText() async {
    let store = makeStore(host: makeHost())

    await store.send(.view(.moveAsideTapped("garden"))) {
      $0.alert = DataFeature.moveAsideAlert(for: garden)
    }

    #expect(
      store.state.alert?.message.map { String(state: $0) }
        == "All of its data and settings move to the quarantine in Settings, Data, where you can still export them. Garden then starts empty."
    )
  }

  @Test func theInfoSheetSaysWhatComesBack() {
    // The info sheet's lines come from the manifests too.
    let rows = DataRow.rows(manifests: [HerbsApplet.manifest, GardenApplet.manifest], sandboxes: [])

    #expect(rows.map(\.cloudCopyNote) == ["Your herbs come back from iCloud.", nil])
  }

  @Test func anAppletWithNoDataCannotMoveAside() async {
    let store = TestStore(
      initialState: DataFeature.State(rows: [DataRow(id: "garden", displayName: "Garden", symbol: "leaf")])
    ) {
      DataFeature()
    } withDependencies: {
      $0.appletHost = makeHost()
      $0.storageRoots = roots
    }

    await store.send(.view(.moveAsideTapped("garden")))
  }
}

/// `garden`, which may schedule notifications, and records each time the host prepares it.
private enum NotifyingGardenApplet: Applet {
  static let manifest = AppletManifest(
    id: "garden",
    displayName: "Garden",
    symbol: "leaf",
    tint: .green,
    capabilities: [.localNotifications(budget: 2)]
  )

  static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.hostLog.record("prepare garden")
  }

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Garden")) { _ in false }
  }
}
