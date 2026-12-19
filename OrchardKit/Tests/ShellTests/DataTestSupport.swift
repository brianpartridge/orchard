import AppletKit
import Dependencies
import Foundation
import Platform

/// 2026-12-12 08:10:00 UTC, the time of every export in these tests.
let exportedAt = Date(timeIntervalSince1970: 1_797_063_000)

/// Makes the file `relativePath` in the sandbox of `id`, with the folders on the way.
func makeSandboxFile(_ relativePath: String, of id: AppletID, in roots: StorageRoots, text: String) throws {
  let url = AppletPaths(id: id, roots: roots).sandbox.appending(path: relativePath)
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(),
    withIntermediateDirectories: true
  )
  try Data(text.utf8).write(to: url, options: .withoutOverwriting)
}

/// Every item below `directory`, by its path relative to `directory`: the
/// contents and dates of each file, and each folder.
func sandboxState(at directory: URL) throws -> [String: ItemState] {
  let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .creationDateKey]
  guard
    let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys))
  else { return [:] }
  let base = directory.resolvingSymlinksInPath().path(percentEncoded: false)
  var items: [String: ItemState] = [:]
  for case let url as URL in enumerator {
    let values = try url.resourceValues(forKeys: keys)
    let path = String(
      url.resolvingSymlinksInPath().path(percentEncoded: false).dropFirst(base.count).drop(while: {
        $0 == "/"
      })
    )
    items[path] = ItemState(
      contents: values.isRegularFile == true ? try Data(contentsOf: url) : nil,
      modified: values.contentModificationDate,
      created: values.creationDate
    )
  }
  return items
}

struct ItemState: Equatable {
  /// `nil` for a folder.
  var contents: Data?
  var modified: Date?
  var created: Date?
}

/// The names in `Application Support/Applets/`, sorted.
func appletFolders(in roots: StorageRoots) throws -> [String] {
  try FileManager.default.contentsOfDirectory(
    atPath: roots.applicationSupport.appending(component: "Applets").path(percentEncoded: false)
  ).sorted()
}

/// Where the export of `id` with the first id of `.incrementing` puts its zip.
func expectedArchive(of id: AppletID, in roots: StorageRoots) -> URL {
  roots.temporary
    .appending(components: "Exports", UUID(0).uuidString, directoryHint: .isDirectory)
    .appending(component: "\(id.rawValue)-20261212T081000Z.zip")
}
