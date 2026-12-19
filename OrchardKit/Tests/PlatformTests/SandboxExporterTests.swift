import AppletKit
import Dependencies
import Foundation
import OrchardTestSupport
import Platform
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
}
