import AppletKit
import ComposableArchitecture
import Foundation
import OrchardTestSupport
import Platform
import SwiftUI
import Testing

@testable import Shell

@MainActor
@Suite struct ExportTests {
  let roots = StorageRoots.testValue
  let log = HostLog()

  /// A host with one applet, `garden`, that records each time it is prepared.
  func makeHost() -> AppletHost {
    withDependencies {
      $0.storageRoots = roots
      $0.hostLog = log
    } operation: {
      AppletHost { [AnyApplet(RecordingGardenApplet.self)] }
    }
  }

  func makeStore(rows: [DataRow], host: AppletHost) -> TestStoreOf<DataFeature> {
    TestStore(initialState: DataFeature.State(rows: IdentifiedArray(uniqueElements: rows))) {
      DataFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.storageRoots = roots
      $0.date.now = exportedAt
      $0.timeZone = TimeZone(identifier: "UTC")!
      $0.uuid = .incrementing
    }
  }

  let garden = DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .bytes(1))

  @Test func theZipHasEveryFile() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    try makeSandboxFile("garden.sqlite-wal", of: "garden", in: roots, text: "wal")
    try makeSandboxFile("Backups/before-migration/garden.sqlite", of: "garden", in: roots, text: "old")
    try makeSandboxFile(".hidden", of: "garden", in: roots, text: "x")
    let store = makeStore(rows: [garden], host: makeHost())
    let archive = expectedArchive(of: "garden", in: roots)

    await store.send(.view(.exportTapped("garden"))) {
      $0.rows[id: "garden"]?.export = .exporting
    }
    await store.receive(\.exportFinished) {
      $0.rows[id: "garden"]?.export = .ready(archive)
    }

    #expect(
      try zipEntries(at: archive) == [
        "garden/garden.sqlite": Data("seeds".utf8),
        "garden/garden.sqlite-wal": Data("wal".utf8),
        "garden/Backups/before-migration/garden.sqlite": Data("old".utf8),
        "garden/.hidden": Data("x".utf8),
      ]
    )
  }

  @Test func exportLeavesTheSandboxAsItWas() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    try makeSandboxFile("Backups/before-migration/garden.sqlite", of: "garden", in: roots, text: "old")
    let sandbox = AppletPaths(id: "garden", roots: roots).sandbox
    let before = try sandboxState(at: sandbox)
    let store = makeStore(rows: [garden], host: makeHost())

    await store.send(.view(.exportTapped("garden"))) {
      $0.rows[id: "garden"]?.export = .exporting
    }
    await store.receive(\.exportFinished) {
      $0.rows[id: "garden"]?.export = .ready(expectedArchive(of: "garden", in: roots))
    }

    #expect(try sandboxState(at: sandbox) == before)
    #expect(try appletFolders(in: roots) == ["garden"])
    #expect(
      !FileManager.default.fileExists(atPath: AppletPaths(id: "garden", roots: roots).quarantine.path())
    )
  }

  @Test func exportResetsTheOpenAppletFirst() async throws {
    let host = makeHost()
    try host.open("garden")
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    let store = makeStore(rows: [garden], host: host)

    await store.send(.view(.exportTapped("garden"))) {
      $0.rows[id: "garden"]?.export = .exporting
    }
    await store.receive(\.exportFinished) {
      $0.rows[id: "garden"]?.export = .ready(expectedArchive(of: "garden", in: roots))
    }

    // The session ended, and the scope went with it: the next open prepares again.
    #expect(host.view(for: "garden") == nil)
    try host.open("garden")
    #expect(log.events == ["prepare garden", "prepare garden"])
  }

  @Test func exportWorksForARetiredApplet() async throws {
    try makeSandboxFile("almanac.sqlite", of: "almanac", in: roots, text: "1897")
    let store = makeStore(rows: [DataRow(id: "almanac", size: .bytes(4))], host: makeHost())
    let archive = expectedArchive(of: "almanac", in: roots)

    await store.send(.view(.exportTapped("almanac"))) {
      $0.rows[id: "almanac"]?.export = .exporting
    }
    await store.receive(\.exportFinished) {
      $0.rows[id: "almanac"]?.export = .ready(archive)
    }

    #expect(try zipEntries(at: archive) == ["almanac/almanac.sqlite": Data("1897".utf8)])
    #expect(log.events.isEmpty)
  }

  @Test func exportWorksWhenTheSizeIsUnknown() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    let store = makeStore(
      rows: [DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .unknown)],
      host: makeHost()
    )
    let archive = expectedArchive(of: "garden", in: roots)

    await store.send(.view(.exportTapped("garden"))) {
      $0.rows[id: "garden"]?.export = .exporting
    }
    await store.receive(\.exportFinished) {
      $0.rows[id: "garden"]?.export = .ready(archive)
    }

    #expect(try zipEntries(at: archive) == ["garden/garden.sqlite": Data("seeds".utf8)])
  }

  @Test func anUnknownSizeWithNoSandboxSaysThereIsNoData() async {
    let store = makeStore(
      rows: [DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .unknown)],
      host: makeHost()
    )

    await store.send(.view(.exportTapped("garden"))) {
      $0.rows[id: "garden"]?.export = .exporting
    }
    await store.receive(\.exportFailed) {
      $0.rows[id: "garden"]?.export = .none
      $0.alert = ExportFailure.noData.alert
    }
  }

  @Test func busyBackgroundWorkStopsTheExport() async throws {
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
    let store = makeStore(rows: [garden], host: host)

    await store.send(.view(.exportTapped("garden"))) {
      $0.rows[id: "garden"]?.export = .exporting
    }
    await store.receive(\.exportFailed) {
      $0.rows[id: "garden"]?.export = .none
      $0.alert = ExportFailure.busy.alert
    }

    #expect(!FileManager.default.fileExists(atPath: roots.temporary.appending(component: "Exports").path()))
    releaseContinuation.yield()
    try await work.value
  }

  @Test func anAppletWithNoDataCannotExport() async {
    let store = makeStore(
      rows: [DataRow(id: "garden", displayName: "Garden", symbol: "leaf")],
      host: makeHost()
    )

    await store.send(.view(.exportTapped("garden")))
  }
}

/// `garden`, which records each time the host prepares it.
private enum RecordingGardenApplet: Applet {
  static let manifest = AppletManifest(id: "garden", displayName: "Garden", symbol: "leaf", tint: .green)

  static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.hostLog.record("prepare garden")
  }

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Garden")) { _ in false }
  }
}
