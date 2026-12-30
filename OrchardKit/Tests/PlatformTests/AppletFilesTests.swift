import Dependencies
import Foundation
@_spi(AppletHost) import Platform
import Testing

@Suite struct AppletFilesTests {
  let roots = StorageRoots.testValue

  func files(for id: String) -> AppletFiles {
    withDependencies {
      $0.date.now = movedAt
      $0.uuid = .incrementing
    } operation: {
      AppletFiles.live(paths: AppletPaths(id: appletID(id), roots: roots))
    }
  }

  @Test(arguments: [
    "/etc/hosts",
    "..",
    "../quotes/quotes.sqlite",
    "notes/../../quotes/quotes.sqlite",
    "./../quotes",
    "..\u{0}",
    "..\u{0}/quotes/quotes.sqlite",
    "outside",
    "outside/secret.txt",
    "secret-link",
  ])
  func rejectsPathsOutsideTheSandbox(path: String) throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try makeFile("secret.txt", in: outside, text: "secret")
    try FileManager.default.createDirectory(at: paths.sandbox, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      at: paths.sandbox.appending(component: "outside"),
      withDestinationURL: outside
    )
    try FileManager.default.createSymbolicLink(
      at: paths.sandbox.appending(component: "secret-link"),
      withDestinationURL: outside.appending(component: "secret.txt")
    )
    let files = files(for: "counter")

    #expect(throws: AppletFilesError.outsideSandbox(path)) { try files.read(path) }
    #expect(throws: AppletFilesError.outsideSandbox(path)) { try files.write(Data("new".utf8), to: path) }
    #expect(throws: AppletFilesError.outsideSandbox(path)) { try files.list(path) }
    #expect(throws: AppletFilesError.outsideSandbox(path)) { try files.moveAside(path, reason: "Test.") }
    #expect(throws: AppletFilesError.outsideSandbox(path)) { try files.url(for: path) }
    #expect(try fileTree(at: outside) == ["secret.txt": "secret"])
    #expect(!exists(paths.quarantine))
  }

  @Test(arguments: ["sandbox", "Applets folder"])
  func refusesALinkedSandbox(link: String) throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try makeFile("counter/secret.txt", in: outside, text: "secret")
    let applets = roots.applicationSupport.appending(component: "Applets")
    if link == "sandbox" {
      try FileManager.default.createDirectory(at: applets, withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(
        at: applets.appending(component: "counter"),
        withDestinationURL: outside.appending(component: "counter")
      )
    } else {
      try FileManager.default.createSymbolicLink(at: applets, withDestinationURL: outside)
    }
    let files = files(for: "counter")

    #expect(throws: AppletSandboxError.linked) { try paths.createSandbox() }
    #expect(throws: AppletFilesError.outsideSandbox("secret.txt")) { try files.read("secret.txt") }
    #expect(throws: AppletFilesError.outsideSandbox("new.txt")) {
      try files.write(Data("new".utf8), to: "new.txt")
    }
    #expect(throws: AppletFilesError.outsideSandbox("")) { try files.list() }
    #expect(throws: AppletFilesError.outsideSandbox("secret.txt")) {
      try files.moveAside("secret.txt", reason: "Test.")
    }
    #expect(throws: AppletFilesError.outsideSandbox("new.txt")) { try files.url(for: "new.txt") }
    #expect(try fileTree(at: outside) == ["counter/secret.txt": "secret"])
    #expect(!exists(paths.quarantine))
  }

  @Test func writesAreAtomic() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("one".utf8), to: "notes/today.txt")
    let held = roots.applicationSupport.appending(components: "Held", "today.txt")
    try FileManager.default.createDirectory(
      at: held.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try FileManager.default.linkItem(at: paths.sandbox.appending(components: "notes", "today.txt"), to: held)

    try files.write(Data("two".utf8), to: "notes/today.txt")

    // A write in place would change the file that the hard link still holds.
    #expect(try String(contentsOf: held, encoding: .utf8) == "one")
    #expect(try fileTree(at: paths.sandbox) == ["notes/today.txt": "two"])
    #expect(try fileTree(at: paths.scratch) == [:])
  }

  @Test func aFailedRenameKeepsTheOldFile() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("one".utf8), to: "notes/today.txt")
    let notes = paths.sandbox.appending(component: "notes")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o555],
      ofItemAtPath: notes.path(percentEncoded: false)
    )
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: notes.path(percentEncoded: false)
      )
    }

    #expect(throws: POSIXError.self) { try files.write(Data("two".utf8), to: "notes/today.txt") }
    #expect(try files.read("notes/today.txt") == Data("one".utf8))
  }

  @Test func writingOverAFolderChangesNothing() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    try makeFile("notes/today.txt", in: paths.sandbox, text: "one")
    let files = files(for: "counter")

    #expect(throws: AppletFilesError.notAFile("notes")) { try files.write(Data("two".utf8), to: "notes") }
    #expect(try fileTree(at: paths.sandbox) == ["notes/today.txt": "one"])
    #expect(!exists(paths.quarantine))
  }

  @Test func replacingAFileKeepsNoCopy() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("one".utf8), to: "notes/today.txt")

    try files.write(Data("two".utf8), to: "notes/today.txt")

    #expect(try files.read("notes/today.txt") == Data("two".utf8))
    #expect(try fileTree(at: paths.sandbox) == ["notes/today.txt": "two"])
    #expect(try fileTree(at: paths.scratch) == [:])
    #expect(!exists(paths.quarantine))
  }

  @Test func movingOverReplacesInOneStep() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("old".utf8), to: "Backups/today.txt")
    try files.write(Data("new".utf8), to: "Backups/partial.txt")
    let held = roots.applicationSupport.appending(components: "Held", "today.txt")
    try FileManager.default.createDirectory(
      at: held.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try FileManager.default.linkItem(
      at: paths.sandbox.appending(components: "Backups", "today.txt"),
      to: held
    )

    try files.move("Backups/partial.txt", over: "Backups/today.txt")

    // A copy into the old file would change the file that the hard link still holds.
    #expect(try String(contentsOf: held, encoding: .utf8) == "old")
    #expect(try fileTree(at: paths.sandbox) == ["Backups/today.txt": "new"])
    #expect(!exists(paths.quarantine))
  }

  @Test func movingOverMakesTheFoldersOnTheWay() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("new".utf8), to: "partial.txt")

    try files.move("partial.txt", over: "Backups/automatic/today.txt")

    #expect(try fileTree(at: paths.sandbox) == ["Backups/automatic/today.txt": "new"])
  }

  @Test(arguments: [
    "/etc/hosts",
    "..",
    "../quotes/quotes.sqlite",
    "..\u{0}/quotes/quotes.sqlite",
    "outside/secret.txt",
    "secret-link",
  ])
  func movingOverRefusesPathsOutsideTheSandbox(path: String) throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try makeFile("secret.txt", in: outside, text: "secret")
    try makeFile("inside.txt", in: paths.sandbox, text: "inside")
    try FileManager.default.createSymbolicLink(
      at: paths.sandbox.appending(component: "outside"),
      withDestinationURL: outside
    )
    try FileManager.default.createSymbolicLink(
      at: paths.sandbox.appending(component: "secret-link"),
      withDestinationURL: outside.appending(component: "secret.txt")
    )
    let files = files(for: "counter")

    #expect(throws: AppletFilesError.outsideSandbox(path)) { try files.move(path, over: "inside.txt") }
    #expect(throws: AppletFilesError.outsideSandbox(path)) { try files.move("inside.txt", over: path) }
    #expect(try fileTree(at: outside) == ["secret.txt": "secret"])
    #expect(
      try String(contentsOf: paths.sandbox.appending(component: "inside.txt"), encoding: .utf8) == "inside"
    )
  }

  @Test func movingAMissingFileChangesNothing() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("old".utf8), to: "Backups/today.txt")

    #expect(throws: POSIXError(.ENOENT)) { try files.move("Backups/partial.txt", over: "Backups/today.txt") }
    #expect(throws: POSIXError(.ENOENT)) {
      try files.move("partial.txt", over: "Backups/automatic/today.txt")
    }
    #expect(try fileTree(at: paths.sandbox) == ["Backups/today.txt": "old"])
    #expect(!exists(paths.sandbox.appending(components: "Backups", "automatic")))
  }

  @Test func movingAFolderOrOverAFolderChangesNothing() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("one".utf8), to: "notes/today.txt")
    try files.write(Data("two".utf8), to: "partial.txt")

    #expect(throws: AppletFilesError.notAFile("notes")) { try files.move("notes", over: "moved") }
    #expect(throws: AppletFilesError.notAFile("notes")) { try files.move("partial.txt", over: "notes") }
    #expect(try fileTree(at: paths.sandbox) == ["notes/today.txt": "one", "partial.txt": "two"])
  }

  @Test func movingAsideKeepsTheFile() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("one".utf8), to: "notes/today.txt")

    try files.moveAside("notes", reason: "The applet cleared its notes.")

    let entry = paths.quarantine.appending(component: "20261212T081000Z")
    #expect(try files.list() == [])
    #expect(try fileTree(at: entry.appending(component: "data")) == ["notes/today.txt": "one"])
    #expect(try QuarantineRecord(entry: entry).item == "notes")
  }

  @Test func movingAsideIntoALinkedQuarantineMovesNothing() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      at: paths.quarantine.deletingLastPathComponent(),
      withDestinationURL: outside
    )
    let files = files(for: "counter")
    try files.write(Data("one".utf8), to: "notes/today.txt")

    #expect(throws: QuarantineError.linked) {
      try files.moveAside("notes", reason: "The applet cleared its notes.")
    }
    #expect(try fileTree(at: paths.sandbox) == ["notes/today.txt": "one"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path(percentEncoded: false)).isEmpty)
  }

  @Test func movingAsideAMissingPathMovesNothing() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("one".utf8), to: "notes/today.txt")

    #expect(throws: QuarantineError.nothingToMove) {
      try files.moveAside("missing.txt", reason: "The applet cleared it.")
    }
    #expect(try fileTree(at: paths.sandbox) == ["notes/today.txt": "one"])
    #expect(!exists(paths.quarantine))
  }

  @Test func aFailedMoveAsideKeepsTheFileAndARecord() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)
    let files = files(for: "counter")
    try files.write(Data("one".utf8), to: "notes/today.txt")
    let notes = paths.sandbox.appending(component: "notes")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o555],
      ofItemAtPath: notes.path(percentEncoded: false)
    )
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: notes.path(percentEncoded: false)
      )
    }

    #expect(throws: CocoaError.self) {
      try files.moveAside("notes/today.txt", reason: "The applet cleared it.")
    }

    let entry = paths.quarantine.appending(component: "20261212T081000Z")
    #expect(try files.read("notes/today.txt") == Data("one".utf8))
    #expect(try fileTree(at: entry.appending(component: "data")) == [:])
    #expect(try QuarantineRecord(entry: entry).item == "notes/today.txt")
  }

  @Test func listsPathsFromTheSandbox() throws {
    let files = files(for: "counter")
    try files.write(Data("b".utf8), to: "notes/b.txt")
    try files.write(Data("a".utf8), to: "notes/a.txt")
    try files.write(Data("c".utf8), to: "counter.json")

    #expect(try files.list() == ["counter.json", "notes"])
    #expect(try files.list("notes") == ["notes/a.txt", "notes/b.txt"])
    #expect(try files.list("./notes/") == ["notes/a.txt", "notes/b.txt"])
  }

  @Test func twoAppletsNeverShareAPath() throws {
    let counter = AppletPaths(id: appletID("counter"), roots: roots)
    let quotes = AppletPaths(id: appletID("counter-quotes"), roots: roots)
    #expect(
      !quotes.sandbox.path(percentEncoded: false).hasPrefix(counter.sandbox.path(percentEncoded: false))
    )
    #expect(!quotes.caches.path(percentEncoded: false).hasPrefix(counter.caches.path(percentEncoded: false)))
    #expect(
      !quotes.scratch.path(percentEncoded: false).hasPrefix(counter.scratch.path(percentEncoded: false))
    )
    #expect(
      !quotes.quarantine.path(percentEncoded: false).hasPrefix(counter.quarantine.path(percentEncoded: false))
    )

    try files(for: "counter").write(Data("counter".utf8), to: "data.json")
    try files(for: "counter-quotes").write(Data("quotes".utf8), to: "data.json")

    #expect(try files(for: "counter").read("data.json") == Data("counter".utf8))
    #expect(try files(for: "counter-quotes").read("data.json") == Data("quotes".utf8))
    #expect(!exists(counter.quarantine))
    #expect(!exists(quotes.quarantine))
  }

  @Test func givesAFileURLInsideTheSandbox() throws {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)

    let url = try files(for: "counter").url(for: "Database/counter.sqlite")

    #expect(url == paths.sandbox.appending(components: "Database", "counter.sqlite"))
    #expect(exists(paths.sandbox.appending(component: "Database")))
    #expect(!exists(url))
  }

  @Test func usesTheSectionTwoFolders() {
    let paths = AppletPaths(id: appletID("counter"), roots: roots)

    #expect(paths.sandbox == roots.applicationSupport.appending(components: "Applets", "counter/"))
    #expect(paths.caches == roots.caches.appending(components: "Applets", "counter/"))
    #expect(paths.scratch == roots.temporary.appending(components: "Applets", "counter/"))
    #expect(paths.quarantine == roots.applicationSupport.appending(components: "Quarantine", "counter/"))
  }

  @Test func outsideAnAppletEveryCallFails() {
    @Dependency(\.appletFiles) var files

    withKnownIssue {
      #expect(throws: AppletFilesError.notScoped) { try files.read("counter.json") }
      #expect(throws: AppletFilesError.notScoped) { try files.write(Data("1".utf8), to: "counter.json") }
      #expect(throws: AppletFilesError.notScoped) { try files.list() }
      #expect(throws: AppletFilesError.notScoped) { try files.move("partial.json", over: "counter.json") }
      #expect(throws: AppletFilesError.notScoped) { try files.moveAside("counter.json", reason: "Test.") }
      #expect(throws: AppletFilesError.notScoped) { try files.url(for: "counter.json") }
    }
  }
}
