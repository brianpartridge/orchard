import Dependencies
import Foundation
@_spi(AppletHost) import Platform
import Testing

@Suite struct QuarantineInventoryTests {
  let roots = StorageRoots.testValue

  func quarantine(_ id: String, at date: Date = movedAt) -> Quarantine {
    withDependencies {
      $0.date.now = date
      $0.uuid = .incrementing
    } operation: {
      Quarantine(paths: AppletPaths(id: appletID(id), roots: roots))
    }
  }

  @Test func listsEveryEntryNewestFirst() throws {
    let later = movedAt.addingTimeInterval(60)
    try makeFile(
      "counter.sqlite",
      in: AppletPaths(id: appletID("counter"), roots: roots).sandbox,
      text: "rows"
    )
    let counter = try quarantine("counter").moveSandbox(reason: "Moved aside in Settings.")
    try makeFile("quotes.sqlite", in: AppletPaths(id: appletID("quotes"), roots: roots).sandbox, text: "day")
    let quotes = try quarantine("quotes").moveSandbox(reason: "Did not open.")
    try makeFile(
      "counter.sqlite",
      in: AppletPaths(id: appletID("counter"), roots: roots).sandbox,
      text: "new"
    )
    let newer = try quarantine("counter", at: later).moveSandbox(reason: "Moved aside again.")

    let entries = try QuarantineInventory(roots: roots).entries()

    #expect(
      entries.map(\.id) == [
        "counter/20261212T081100Z", "counter/20261212T081000Z", "quotes/20261212T081000Z",
      ]
    )
    #expect(entries.map(\.url) == [newer, counter, quotes])
    #expect(
      entries[2].record
        == QuarantineRecord(applet: "quotes", reason: "Did not open.", movedAt: movedAt, item: nil)
    )
    #expect(entries[2].movedAt == movedAt)
    let recordSize = try Data(contentsOf: quotes.appending(component: QuarantineRecord.fileName)).count
    #expect(entries[2].byteCount == Int64(recordSize + 3))
  }

  @Test func anUnreadableRecordKeepsTheEntry() throws {
    let entry = roots.applicationSupport.appending(components: "Quarantine", "counter", "20261212T081000Z")
    try makeFile("data/counter.sqlite", in: entry, text: "rows")
    try makeFile(QuarantineRecord.fileName, in: entry, text: "not json")

    let entries = try QuarantineInventory(roots: roots).entries()

    #expect(entries.count == 1)
    #expect(entries.first?.record == nil)
    // The time comes from the folder's name.
    #expect(entries.first?.movedAt == movedAt)
    #expect(entries.first?.byteCount == 12)
  }

  @Test func takesTheTimeFromANameWithAnID() throws {
    let entry = roots.applicationSupport.appending(
      components: "Quarantine",
      "counter",
      "20261212T081000Z-0000000a"
    )
    try makeFile("data/counter.sqlite", in: entry, text: "rows")

    #expect(try QuarantineInventory(roots: roots).entries().first?.movedAt == movedAt)
  }

  @Test func leavesOutWhatOrchardDidNotMake() throws {
    let quarantine = roots.applicationSupport.appending(component: "Quarantine", directoryHint: .isDirectory)
    try makeFile("Not An ID/20261212T081000Z/reason.json", in: quarantine, text: "{}")
    try makeFile("loose.txt", in: quarantine, text: "loose")
    try makeFile("counter/loose.txt", in: quarantine, text: "loose")
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try makeFile("20261212T081000Z/reason.json", in: outside, text: "{}")
    try FileManager.default.createSymbolicLink(
      at: quarantine.appending(component: "quotes"),
      withDestinationURL: outside
    )

    #expect(try QuarantineInventory(roots: roots).entries().isEmpty)
  }

  @Test func noQuarantineListsNothing() throws {
    #expect(try QuarantineInventory(roots: roots).entries().isEmpty)
  }

  @Test func refusesALinkedQuarantineFolder() throws {
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try makeFile("counter/20261212T081000Z/reason.json", in: outside, text: "{}")
    try FileManager.default.createSymbolicLink(
      at: roots.applicationSupport.appending(component: "Quarantine"),
      withDestinationURL: outside
    )

    #expect(throws: DataInventoryError.linked) { try QuarantineInventory(roots: roots).entries() }
  }

  @Test func anUnlistableAppletFolderThrows() throws {
    try makeFile(
      "counter.sqlite",
      in: AppletPaths(id: appletID("counter"), roots: roots).sandbox,
      text: "rows"
    )
    try quarantine("counter").moveSandbox(reason: "Moved aside in Settings.")
    let folder = AppletPaths(id: appletID("counter"), roots: roots).quarantine
    let path = folder.path(percentEncoded: false)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }

    // The list says that it could not read the folder, and leaves out nothing silently.
    #expect(throws: (any Error).self) { try QuarantineInventory(roots: roots).entries() }
  }
}
