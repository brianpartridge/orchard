import Foundation
import OrchardTestSupport
import Testing

@testable import Platform

@Suite struct ZipWriterTests {
  let root = StorageRoots.testValue.temporary
  let writer = ZipWriter(timeZone: TimeZone(identifier: "America/New_York")!)

  @Test func storesEveryFileBelowTheFolderName() throws {
    let folder = root.appending(component: "garden", directoryHint: .isDirectory)
    try makeFile("garden.sqlite", in: folder, text: "seeds")
    try makeFile("Backups/before-migration/garden.sqlite", in: folder, text: "old")
    try makeFile(".hidden", in: folder, text: "")
    try makeFile("Beete/Möhren.txt", in: folder, text: "orange")
    let zip = root.appending(component: "garden.zip")

    try writer.zip(folder, to: zip)

    #expect(
      try zipEntries(at: zip) == [
        "garden/garden.sqlite": Data("seeds".utf8),
        "garden/Backups/before-migration/garden.sqlite": Data("old".utf8),
        "garden/.hidden": Data(),
        "garden/Beete/Möhren.txt": Data("orange".utf8),
      ]
    )
  }

  @Test func keepsFoldersAndPermissions() throws {
    let folder = root.appending(component: "garden", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: folder.appending(component: "Empty", directoryHint: .isDirectory),
      withIntermediateDirectories: true
    )
    try makeFile("secret", in: folder, text: "key")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o600],
      ofItemAtPath: folder.appending(component: "secret").path(percentEncoded: false)
    )
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755],
      ofItemAtPath: folder.appending(component: "Empty").path(percentEncoded: false)
    )
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755],
      ofItemAtPath: folder.path(percentEncoded: false)
    )
    let zip = root.appending(component: "garden.zip")

    try writer.zip(folder, to: zip)

    #expect(
      try zipModes(at: zip) == [
        "garden/": 0o040755,
        "garden/Empty/": 0o040755,
        "garden/secret": 0o100600,
      ]
    )
  }

  @Test func storesALinkAsItsTargetWithoutFollowingIt() throws {
    let folder = root.appending(component: "garden", directoryHint: .isDirectory)
    try makeFile("outside.txt", in: root, text: "not in the sandbox")
    try makeFile("Outside/secret.txt", in: root, text: "not in the sandbox")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: folder.appending(component: "link").path(percentEncoded: false),
      withDestinationPath: "../outside.txt"
    )
    try FileManager.default.createSymbolicLink(
      atPath: folder.appending(component: "folderLink").path(percentEncoded: false),
      withDestinationPath: "../Outside"
    )
    let zip = root.appending(component: "garden.zip")

    try writer.zip(folder, to: zip)

    #expect(
      try zipEntries(at: zip) == [
        "garden/link": Data("../outside.txt".utf8),
        "garden/folderLink": Data("../Outside".utf8),
      ]
    )
    #expect(try zipModes(at: zip)["garden/link"].map { $0 & 0o170000 } == 0o120000)
    #expect(try zipModes(at: zip)["garden/folderLink"].map { $0 & 0o170000 } == 0o120000)
  }

  @Test func neverOverwritesAFile() throws {
    let folder = root.appending(component: "garden", directoryHint: .isDirectory)
    try makeFile("garden.sqlite", in: folder, text: "seeds")
    try makeFile("garden.zip", in: root, text: "already here")
    let zip = root.appending(component: "garden.zip")

    #expect(throws: (any Error).self) { try writer.zip(folder, to: zip) }
    #expect(try String(contentsOf: zip, encoding: .utf8) == "already here")
  }

  @Test func aFailureLeavesNoZip() throws {
    let folder = root.appending(component: "garden", directoryHint: .isDirectory)
    try makeFile("garden.sqlite", in: folder, text: "seeds")
    try makeFile("locked", in: folder, text: "key")
    let locked = folder.appending(component: "locked").path(percentEncoded: false)
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked) }
    let zip = root.appending(component: "garden.zip")

    #expect(throws: (any Error).self) { try writer.zip(folder, to: zip) }
    #expect(!FileManager.default.fileExists(atPath: zip.path(percentEncoded: false)))
  }

  @Test func checksumsMatchTheStandard() {
    var crc = CRC32()
    crc.update(Data("123456789".utf8))

    #expect(crc.value == 0xCBF4_3926)
    #expect(CRC32().value == 0)
  }

  @Test func datesAreLocalTimeInMSDOSFormat() {
    // 2026-12-12 08:10:07 UTC is 03:10:07 in New York.
    let stamp = writer.dosDateTime(movedAt.addingTimeInterval(7))

    #expect(stamp == ZipWriter.DOSDateTime(date: 46 << 9 | 12 << 5 | 12, time: 3 << 11 | 10 << 5 | 3))
  }

  @Test func datesBefore1980BecomeTheFirstDayOf1980() {
    let stamp = writer.dosDateTime(Date(timeIntervalSince1970: 0))

    #expect(stamp == ZipWriter.DOSDateTime(date: 1 << 5 | 1, time: 0))
  }
}
