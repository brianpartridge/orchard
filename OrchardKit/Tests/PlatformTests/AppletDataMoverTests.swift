import Dependencies
import Foundation
import Testing

@_spi(AppletHost) @testable import Platform

@Suite struct AppletDataMoverTests {
  let roots = StorageRoots.testValue
  let suites = UserDefaultsSuites.testValue
  let center = InMemoryNotificationCenter(
    pending: [systemRequest("a", of: "counter"), systemRequest("a", of: "quotes")],
    delivered: [systemRequest("b", of: "counter"), systemRequest("b", of: "quotes")]
  )

  var paths: AppletPaths { AppletPaths(id: appletID("counter"), roots: roots) }

  func withMover<Value>(_ operation: (AppletDataMover) async throws -> Value) async rethrows -> Value {
    try await withDependencies {
      $0.storageRoots = roots
      $0.userDefaultsSuites = suites
      $0.systemNotificationCenter = center.center
      $0.date.now = movedAt
      $0.uuid = .incrementing
    } operation: {
      try await operation(AppletDataMover())
    }
  }

  @Test func movesTheSandboxAndTheSettings() async throws {
    try makeFile("counter.sqlite", in: paths.sandbox, text: "rows")
    let counter = suites.defaults(for: appletID("counter"))
    counter.set("green", forKey: "colour")
    counter.set(Data("7".utf8), forKey: "count.v1")
    suites.defaults(for: appletID("quotes")).set("blue", forKey: "colour")

    let entry = try await withMover {
      try $0.moveAside(appletID("counter"), reason: "Moved aside in Settings.")
    }

    #expect(entry == paths.quarantine.appending(component: "20261212T081000Z", directoryHint: .isDirectory))
    #expect(!exists(paths.sandbox))
    #expect(try fileTree(at: entry.appending(component: "data")) == ["counter.sqlite": "rows"])
    let settings = try PropertyListSerialization.propertyList(
      from: Data(contentsOf: entry.appending(component: "settings.plist")),
      format: nil
    )
    #expect(settings as? NSDictionary == ["colour": "green", "count.v1": Data("7".utf8)])
    #expect(suites.storedValues(for: appletID("counter")).isEmpty)
    #expect(counter.object(forKey: "colour") == nil)
    #expect(suites.defaults(for: appletID("quotes")).string(forKey: "colour") == "blue")
  }

  @Test func noSettingsWritesNoSettingsFile() async throws {
    try makeFile("counter.sqlite", in: paths.sandbox, text: "rows")

    let entry = try await withMover {
      try $0.moveAside(appletID("counter"), reason: "Moved aside in Settings.")
    }

    #expect(!exists(entry.appending(component: "settings.plist")))
    #expect(try QuarantineRecord(entry: entry).reason == "Moved aside in Settings.")
  }

  @Test func aFailedMoveKeepsTheSettings() async throws {
    try makeFile("counter.sqlite", in: paths.sandbox, text: "rows")
    suites.defaults(for: appletID("counter")).set("green", forKey: "colour")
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

    await #expect(throws: CocoaError.self) {
      try await withMover { try $0.moveAside(appletID("counter"), reason: "Moved aside in Settings.") }
    }

    #expect(try fileTree(at: paths.sandbox) == ["counter.sqlite": "rows"])
    #expect(suites.defaults(for: appletID("counter")).string(forKey: "colour") == "green")
  }

  @Test func refusesWhenThereIsNoSandbox() async throws {
    suites.defaults(for: appletID("counter")).set("green", forKey: "colour")

    await #expect(throws: QuarantineError.nothingToMove) {
      try await withMover { try $0.moveAside(appletID("counter"), reason: "Moved aside in Settings.") }
    }

    #expect(suites.defaults(for: appletID("counter")).string(forKey: "colour") == "green")
  }

  @Test func refusesALinkedSandbox() async throws {
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try makeFile("secret.txt", in: outside, text: "secret")
    try FileManager.default.createDirectory(
      at: paths.sandbox.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try FileManager.default.createSymbolicLink(at: paths.sandbox, withDestinationURL: outside)

    await #expect(throws: AppletSandboxError.linked) {
      try await withMover { try $0.moveAside(appletID("counter"), reason: "Moved aside in Settings.") }
    }

    #expect(!exists(paths.quarantine))
    #expect(try fileTree(at: outside) == ["secret.txt": "secret"])
  }

  @Test func refusesALinkedQuarantine() throws {
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      at: paths.quarantine.deletingLastPathComponent(),
      withDestinationURL: outside
    )
    try expectALinkStopsTheMove(outside: outside)
  }

  @Test func refusesALinkedQuarantineFolderOfTheApplet() throws {
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: paths.quarantine.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try FileManager.default.createSymbolicLink(at: paths.quarantine, withDestinationURL: outside)
    try expectALinkStopsTheMove(outside: outside)
  }

  /// Tries to move a sandbox with one file and a setting aside, and checks
  /// that nothing moved, nothing was written to `outside`, and the setting stayed.
  func expectALinkStopsTheMove(outside: URL) throws {
    try makeFile("counter.sqlite", in: paths.sandbox, text: "rows")
    suites.defaults(for: appletID("counter")).set("green", forKey: "colour")

    #expect(throws: QuarantineError.linked) {
      try withDependencies {
        $0.storageRoots = roots
        $0.userDefaultsSuites = suites
        $0.systemNotificationCenter = center.center
        $0.date.now = movedAt
        $0.uuid = .incrementing
      } operation: {
        try AppletDataMover().moveAside(appletID("counter"), reason: "Moved aside in Settings.")
      }
    }

    #expect(try fileTree(at: paths.sandbox) == ["counter.sqlite": "rows"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path(percentEncoded: false)).isEmpty)
    #expect(suites.defaults(for: appletID("counter")).string(forKey: "colour") == "green")
  }

  @Test func cancelsOnlyTheAppletsNotifications() async {
    await withMover { await $0.cancelNotifications(of: appletID("counter")) }

    #expect(center.pending == [systemRequest("a", of: "quotes")])
    #expect(center.delivered == [systemRequest("b", of: "quotes")])
  }
}
