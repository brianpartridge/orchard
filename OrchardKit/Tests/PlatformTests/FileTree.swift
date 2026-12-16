import AppletKit
import Foundation
import Platform

/// 2026-12-12 08:10:00 UTC, the time of every move in these tests.
let movedAt = Date(timeIntervalSince1970: 1_797_063_000)

/// Every name that a move at `movedAt` tries, with incrementing ids.
let everyStampAtMovedAt = [
  "20261212T081000Z",
  "20261212T081000Z-00000000",
  "20261212T081000Z-00000001",
  "20261212T081000Z-00000002",
  "20261212T081000Z-00000003",
  "20261212T081000Z-00000004",
  "20261212T081000Z-00000005",
  "20261212T081000Z-00000006",
  "20261212T081000Z-00000007",
  "20261212T081000Z-00000008",
  "20261212T081000Z-00000009",
  "20261212T081000Z-0000000a",
  "20261212T081000Z-0000000b",
  "20261212T081000Z-0000000c",
  "20261212T081000Z-0000000d",
  "20261212T081000Z-0000000e",
]

func appletID(_ rawValue: String) -> AppletID {
  guard let id = AppletID(rawValue: rawValue) else { preconditionFailure("\(rawValue) is not an applet id") }
  return id
}

/// Every file below `root`, by its path relative to `root`, with its text.
func fileTree(at root: URL) throws -> [String: String] {
  let base = root.resolvingSymlinksInPath().path(percentEncoded: false)
  guard
    let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
  else { return [:] }
  var files: [String: String] = [:]
  for case let url as URL in enumerator
  where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
    let path = url.resolvingSymlinksInPath().path(percentEncoded: false).dropFirst(base.count)
    let relativePath = String(path.drop(while: { $0 == "/" }))
    files[relativePath] = try String(contentsOf: url, encoding: .utf8)
  }
  return files
}

/// Makes `relativePath` below `root`, with the folders on the way.
func makeFile(_ relativePath: String, in root: URL, text: String) throws {
  let url = root.appending(path: relativePath)
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(),
    withIntermediateDirectories: true
  )
  try Data(text.utf8).write(to: url, options: .withoutOverwriting)
}

func exists(_ url: URL) -> Bool {
  FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
}
