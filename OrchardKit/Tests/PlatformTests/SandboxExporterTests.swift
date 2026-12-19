import AppletKit
import Dependencies
import Foundation
import OrchardTestSupport
@_spi(AppletHost) import Platform
import Testing

@Suite struct SandboxExporterTests {
  let roots = StorageRoots.testValue

  func makeExporter() -> SandboxExporter {
    withDependencies {
      $0.date.now = movedAt
      $0.timeZone = TimeZone(identifier: "UTC")!
      $0.uuid = .incrementing
    } operation: {
      SandboxExporter(roots: roots)
    }
  }

  @Test func copiesTheSandboxAndZipsTheCopy() throws {
    let sandbox = AppletPaths(id: appletID("garden"), roots: roots).sandbox
    try makeFile("garden.sqlite", in: sandbox, text: "seeds")
    let exporter = makeExporter()

    let copy = try exporter.copySandbox(of: appletID("garden"))
    let archive = try exporter.archive(copy)

    #expect(try fileTree(at: copy.directory) == ["garden.sqlite": "seeds"])
    #expect(archive.lastPathComponent == "garden-20261212T081000Z.zip")
    #expect(try zipEntries(at: archive) == ["garden/garden.sqlite": Data("seeds".utf8)])
  }

  @Test func copiesAQuarantineEntryAndZipsTheCopy() throws {
    let paths = AppletPaths(id: appletID("garden"), roots: roots)
    try makeFile("garden.sqlite", in: paths.sandbox, text: "seeds")
    let moved = try withDependencies {
      $0.date.now = movedAt
    } operation: {
      try Quarantine(paths: paths).moveSandbox(reason: "Moved aside in Settings.")
    }
    let entry = try #require(QuarantineInventory(roots: roots).entries().first)
    let record = try Data(contentsOf: moved.appending(component: QuarantineRecord.fileName))
    let exporter = makeExporter()

    let copy = try exporter.copyEntry(entry)
    let archive = try exporter.archive(copy)

    #expect(archive.lastPathComponent == "garden-quarantine-20261212T081000Z.zip")
    #expect(
      try zipEntries(at: archive) == [
        "garden/data/garden.sqlite": Data("seeds".utf8),
        "garden/reason.json": record,
      ]
    )
    // The entry is as it was.
    #expect(
      try fileTree(at: moved) == [
        "data/garden.sqlite": "seeds",
        "reason.json": String(decoding: record, as: UTF8.self),
      ]
    )
  }

  @Test func aMissingEntryHasNothingToExport() throws {
    let entry = QuarantineEntry(
      applet: appletID("garden"),
      name: "20261212T081000Z",
      url: AppletPaths(id: appletID("garden"), roots: roots).quarantine.appending(
        component: "20261212T081000Z"
      ),
      record: nil,
      byteCount: nil
    )

    #expect(throws: SandboxExportError.nothingToExport) { try makeExporter().copyEntry(entry) }
  }

  @Test(arguments: ["sandbox", "Applets folder"])
  func refusesALinkedSandbox(link: String) throws {
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try makeFile("garden/secret.txt", in: outside, text: "secret")
    let applets = roots.applicationSupport.appending(component: "Applets")
    if link == "sandbox" {
      try FileManager.default.createDirectory(at: applets, withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(
        at: applets.appending(component: "garden"),
        withDestinationURL: outside.appending(component: "garden")
      )
    } else {
      try FileManager.default.createSymbolicLink(at: applets, withDestinationURL: outside)
    }

    #expect(throws: SandboxExportError.linked) { try makeExporter().copySandbox(of: appletID("garden")) }
    // Nothing was copied.
    #expect(
      !FileManager.default.fileExists(
        atPath: roots.temporary.appending(component: "Exports").path(percentEncoded: false)
      )
    )
    #expect(try fileTree(at: outside) == ["garden/secret.txt": "secret"])
  }

  @Test(arguments: ["entry", "applet folder", "Quarantine folder"])
  func refusesALinkedQuarantineEntry(link: String) throws {
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    try makeFile("garden/20261212T081000Z/data/secret.txt", in: outside, text: "secret")
    let quarantine = roots.applicationSupport.appending(component: "Quarantine")
    switch link {
    case "entry":
      try FileManager.default.createDirectory(
        at: quarantine.appending(component: "garden"),
        withIntermediateDirectories: true
      )
      try FileManager.default.createSymbolicLink(
        at: quarantine.appending(components: "garden", "20261212T081000Z"),
        withDestinationURL: outside.appending(components: "garden", "20261212T081000Z")
      )
    case "applet folder":
      try FileManager.default.createDirectory(at: quarantine, withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(
        at: quarantine.appending(component: "garden"),
        withDestinationURL: outside.appending(component: "garden")
      )
    default:
      try FileManager.default.createSymbolicLink(at: quarantine, withDestinationURL: outside)
    }
    // An entry listed before the link was made.
    let entry = QuarantineEntry(
      applet: appletID("garden"),
      name: "20261212T081000Z",
      url: AppletPaths(id: appletID("garden"), roots: roots).quarantine.appending(
        component: "20261212T081000Z",
        directoryHint: .isDirectory
      ),
      record: nil,
      byteCount: nil
    )

    #expect(throws: SandboxExportError.linked) { try makeExporter().copyEntry(entry) }
    // Nothing was copied.
    #expect(
      !FileManager.default.fileExists(
        atPath: roots.temporary.appending(component: "Exports").path(percentEncoded: false)
      )
    )
    #expect(try fileTree(at: outside) == ["garden/20261212T081000Z/data/secret.txt": "secret"])
  }
}
