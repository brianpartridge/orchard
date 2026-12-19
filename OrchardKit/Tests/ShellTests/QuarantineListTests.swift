import AppletKit
import ComposableArchitecture
import Foundation
import OrchardTestSupport
@_spi(AppletHost) import Platform
import Testing

@testable import Shell

@MainActor
@Suite struct QuarantineListTests {
  let roots = StorageRoots.testValue

  func makeStore(_ state: DataFeature.State = DataFeature.State()) -> TestStoreOf<DataFeature> {
    TestStore(initialState: state) {
      DataFeature()
    } withDependencies: {
      $0.appletHost = AppletHost { [AnyApplet(GardenApplet.self)] }
      $0.storageRoots = roots
      $0.date.now = exportedAt
      $0.timeZone = TimeZone(identifier: "UTC")!
      $0.uuid = .incrementing
    }
  }

  /// Moves the sandbox of `id`, with one file, aside at `date`.
  func quarantine(
    _ id: AppletID,
    file: String,
    text: String,
    reason: String,
    at date: Date = exportedAt
  ) throws -> URL {
    try makeSandboxFile(file, of: id, in: roots, text: text)
    return try withDependencies {
      $0.date.now = date
    } operation: {
      try Quarantine(paths: AppletPaths(id: id, roots: roots)).moveSandbox(reason: reason)
    }
  }

  /// The size of `entry`: its `reason.json` and its data of `dataSize` bytes.
  func size(of entry: URL, dataSize: Int) throws -> Int64 {
    Int64(try Data(contentsOf: entry.appending(component: QuarantineRecord.fileName)).count + dataSize)
  }

  @Test func showsTheReason() async throws {
    let garden = try quarantine(
      "garden",
      file: "garden.sqlite",
      text: "seeds",
      reason: "Moved aside in Settings."
    )
    let almanac = try quarantine(
      "almanac",
      file: "almanac.sqlite",
      text: "1897",
      reason: "The database did not open.",
      at: exportedAt.addingTimeInterval(60)
    )
    let almanacSize = try size(of: almanac, dataSize: 4)
    let gardenSize = try size(of: garden, dataSize: 5)
    let store = makeStore()

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [DataRow(id: "garden", displayName: "Garden", symbol: "leaf")]
      $0.entries = [
        QuarantineRow(
          entry: QuarantineEntry(
            applet: "almanac",
            name: "20261212T081100Z",
            url: almanac,
            record: QuarantineRecord(
              applet: "almanac",
              reason: "The database did not open.",
              movedAt: exportedAt.addingTimeInterval(60),
              item: nil
            ),
            byteCount: almanacSize
          )
        ),
        QuarantineRow(
          entry: QuarantineEntry(
            applet: "garden",
            name: "20261212T081000Z",
            url: garden,
            record: QuarantineRecord(
              applet: "garden",
              reason: "Moved aside in Settings.",
              movedAt: exportedAt,
              item: nil
            ),
            byteCount: gardenSize
          ),
          displayName: "Garden",
          symbol: "leaf"
        ),
      ]
    }

    #expect(store.state.entries.map(\.reason) == ["The database did not open.", "Moved aside in Settings."])
    #expect(store.state.entries.map(\.movedAt) == [exportedAt.addingTimeInterval(60), exportedAt])
  }

  @Test func exportsAnEntry() async throws {
    let moved = try quarantine(
      "garden",
      file: "garden.sqlite",
      text: "seeds",
      reason: "Moved aside in Settings."
    )
    let record = try Data(contentsOf: moved.appending(component: QuarantineRecord.fileName))
    let entries = try QuarantineInventory(roots: roots).entries()
    let row = QuarantineRow(entry: try #require(entries.first), displayName: "Garden", symbol: "leaf")
    let store = makeStore(DataFeature.State(entries: [row]))
    let archive = roots.temporary
      .appending(components: "Exports", UUID(0).uuidString, directoryHint: .isDirectory)
      .appending(component: "garden-quarantine-20261212T081000Z.zip")

    await store.send(.view(.exportEntryTapped(row.id))) {
      $0.entries[id: row.id]?.export = .exporting
    }
    await store.receive(\.entryExportFinished) {
      $0.entries[id: row.id]?.export = .ready(archive)
    }

    #expect(
      try zipEntries(at: archive) == [
        "garden/data/garden.sqlite": Data("seeds".utf8),
        "garden/reason.json": record,
      ]
    )
    // The entry is still there, as it was.
    #expect(try QuarantineInventory(roots: roots).entries() == entries)
  }

  @Test func loadingAgainKeepsAReadyZip() async throws {
    _ = try quarantine("garden", file: "garden.sqlite", text: "seeds", reason: "Moved aside in Settings.")
    let entries = try QuarantineInventory(roots: roots).entries()
    let zip = URL(filePath: "/tmp/garden.zip")
    var row = QuarantineRow(entry: try #require(entries.first), displayName: "Garden", symbol: "leaf")
    row.export = .ready(zip)
    let store = makeStore(
      DataFeature.State(
        rows: [
          DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .bytes(5), export: .ready(zip))
        ],
        entries: [row]
      )
    )

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows[id: "garden"]?.size = .noData
    }
  }

  @Test func anUnreadableQuarantineSaysSo() async throws {
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: outside.appending(components: "garden", "20261212T081000Z"),
      withIntermediateDirectories: true
    )
    try FileManager.default.createSymbolicLink(
      at: roots.applicationSupport.appending(component: "Quarantine"),
      withDestinationURL: outside
    )
    // A line from an earlier load, whose export runs.
    var exporting = QuarantineRow(
      entry: QuarantineEntry(
        applet: "garden",
        name: "20261212T080000Z",
        url: AppletPaths(id: "garden", roots: roots).quarantine.appending(component: "20261212T080000Z"),
        record: nil,
        byteCount: nil
      )
    )
    exporting.export = .exporting
    let store = makeStore(DataFeature.State(entries: [exporting]))

    // The list is unknown, which the screen says, not empty. The earlier
    // line stays, so its export can finish.
    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [DataRow(id: "garden", displayName: "Garden", symbol: "leaf")]
      $0.quarantineIsUnreadable = true
    }
  }

  @Test func aReadableQuarantineIsNoLongerUnreadable() async {
    let store = makeStore(DataFeature.State(quarantineIsUnreadable: true))

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [DataRow(id: "garden", displayName: "Garden", symbol: "leaf")]
      $0.quarantineIsUnreadable = false
    }
  }

  @Test func aMissingEntrySaysSo() async throws {
    let entry = QuarantineEntry(
      applet: "garden",
      name: "20261212T081000Z",
      url: AppletPaths(id: "garden", roots: roots).quarantine.appending(component: "20261212T081000Z"),
      record: nil,
      byteCount: nil
    )
    let store = makeStore(DataFeature.State(entries: [QuarantineRow(entry: entry)]))

    await store.send(.view(.exportEntryTapped(entry.id))) {
      $0.entries[id: entry.id]?.export = .exporting
    }
    await store.receive(\.entryExportFailed) {
      $0.entries[id: entry.id]?.export = .none
      $0.alert = ExportFailure.noData.alert
    }
  }
}
