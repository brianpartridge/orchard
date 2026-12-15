import Dependencies
import Foundation
import Platform
import Testing

@Suite struct QuarantineTests {
  let paths = AppletPaths(id: appletID("counter"), roots: .testValue)

  var quarantine: Quarantine {
    withDependencies {
      $0.date.now = movedAt
      $0.uuid = .incrementing
    } operation: {
      Quarantine(paths: paths)
    }
  }

  @Test func movesTheWholeDirectory() throws {
    try makeFile("counter.sqlite", in: paths.sandbox, text: "rows")
    try makeFile("Backups/v1/counter.sqlite", in: paths.sandbox, text: "older rows")

    let entry = try quarantine.moveSandbox(reason: "Moved aside in Settings.")

    #expect(!exists(paths.sandbox))
    #expect(entry == paths.quarantine.appending(component: "20261212T081000Z", directoryHint: .isDirectory))
    #expect(
      try fileTree(at: entry.appending(component: "data")) == [
        "counter.sqlite": "rows",
        "Backups/v1/counter.sqlite": "older rows",
      ]
    )
    #expect(exists(entry.appending(component: "reason.json")))
  }

  @Test func recordsTheReason() throws {
    try makeFile("counter.sqlite", in: paths.sandbox, text: "rows")

    let entry = try quarantine.moveSandbox(reason: "Moved aside in Settings.")

    #expect(
      try QuarantineRecord(entry: entry)
        == QuarantineRecord(
          applet: "counter",
          reason: "Moved aside in Settings.",
          movedAt: movedAt,
          item: nil
        )
    )
  }

  @Test func twoMovesInOneSecondDoNotMeet() throws {
    try makeFile("counter.sqlite", in: paths.sandbox, text: "first")
    let first = try quarantine.moveSandbox(reason: "First move.")
    try makeFile("counter.sqlite", in: paths.sandbox, text: "second")
    let second = try quarantine.moveSandbox(reason: "Second move.")

    #expect(first.lastPathComponent == "20261212T081000Z")
    #expect(second.lastPathComponent == "20261212T081000Z-00000000")
    #expect(try fileTree(at: first.appending(component: "data")) == ["counter.sqlite": "first"])
    #expect(try fileTree(at: second.appending(component: "data")) == ["counter.sqlite": "second"])
    #expect(try QuarantineRecord(entry: first).reason == "First move.")
    #expect(try QuarantineRecord(entry: second).reason == "Second move.")
  }

  @Test func aFailedMoveKeepsTheSandboxAndARecord() throws {
    try makeFile("counter.sqlite", in: paths.sandbox, text: "rows")
    let applets = paths.sandbox.deletingLastPathComponent()
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o555],
      ofItemAtPath: applets.path(percentEncoded: false)
    )
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: applets.path(percentEncoded: false)
      )
    }

    #expect(throws: CocoaError.self) { try quarantine.moveSandbox(reason: "Moved aside in Settings.") }

    let entry = paths.quarantine.appending(component: "20261212T081000Z")
    #expect(try fileTree(at: paths.sandbox) == ["counter.sqlite": "rows"])
    #expect(!exists(entry.appending(component: "data")))
    #expect(try QuarantineRecord(entry: entry).reason == "Moved aside in Settings.")
  }

  @Test func refusesWhenThereIsNoSandbox() throws {
    #expect(throws: QuarantineError.nothingToMove) {
      try quarantine.moveSandbox(reason: "Moved aside in Settings.")
    }
    #expect(!exists(paths.quarantine))
  }
}
