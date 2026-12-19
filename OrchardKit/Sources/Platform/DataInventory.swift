import AppletKit
import Foundation

/// The sandbox directories in `Application Support/Applets/`, with their sizes.
///
/// It reads only the names and sizes that the file system keeps about each
/// item. So it opens no file inside a sandbox, and it needs no applet: a
/// sandbox whose applet is not in this build is listed too.
public struct DataInventory: Sendable {
  public let roots: StorageRoots

  public init(roots: StorageRoots) {
    self.roots = roots
  }

  /// Every sandbox directory, sorted by id, with the size of its files.
  ///
  /// An item whose name is no applet id, a file, and a symbolic link are not
  /// sandboxes the shell made, so they are left out. A symbolic link inside a
  /// sandbox counts as the link, not as what it points to. When an item in a
  /// sandbox cannot be read, that sandbox has no size, and the others keep
  /// theirs.
  ///
  /// - Throws: ``DataInventoryError/linked`` when the `Applets` folder is a
  ///   symbolic link, and lists nothing behind it, or the error of listing
  ///   the `Applets` folder itself.
  public func sandboxes() throws -> [SandboxSize] {
    let applets = roots.applicationSupport.appending(component: "Applets", directoryHint: .isDirectory)
    guard !isSymbolicLink(applets) else { throw DataInventoryError.linked }
    let items: [URL]
    do {
      items = try FileManager.default.contentsOfDirectory(
        at: applets,
        includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
      )
    } catch CocoaError.fileReadNoSuchFile {
      return []
    }
    var sandboxes: [SandboxSize] = []
    for item in items {
      guard let id = AppletID(rawValue: item.lastPathComponent) else { continue }
      guard let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
        sandboxes.append(SandboxSize(id: id, byteCount: nil))
        continue
      }
      guard values.isSymbolicLink != true, values.isDirectory == true else { continue }
      sandboxes.append(SandboxSize(id: id, byteCount: try? byteCount(below: item)))
    }
    return sandboxes.sorted { $0.id.rawValue < $1.id.rawValue }
  }

  /// The sum of the sizes of the files and symbolic links below `directory`,
  /// as the file system records them. The enumerator does not follow
  /// symbolic links, and a link's size is the length of its own target path.
  private func byteCount(below directory: URL) throws -> Int64 {
    let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
    var failure: (any Error)?
    guard
      let enumerator = FileManager.default.enumerator(
        at: directory,
        includingPropertiesForKeys: keys,
        options: [],
        errorHandler: { _, error in
          failure = error
          return false
        }
      )
    else { throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: directory]) }
    var total: Int64 = 0
    for case let url as URL in enumerator {
      let values = try url.resourceValues(forKeys: Set(keys))
      if values.isRegularFile == true || values.isSymbolicLink == true {
        total += Int64(values.fileSize ?? 0)
      }
    }
    if let failure { throw failure }
    return total
  }
}

/// Why the sandboxes could not be listed.
public enum DataInventoryError: Error, Equatable, Sendable {
  /// The `Applets` folder is a symbolic link.
  case linked
}

/// A sandbox directory and the size of its files.
public struct SandboxSize: Equatable, Sendable {
  public var id: AppletID
  /// The sum of the sizes of the files and symbolic links in the sandbox, in bytes, or `nil`
  /// when an item in the sandbox could not be read.
  public var byteCount: Int64?

  public init(id: AppletID, byteCount: Int64?) {
    self.id = id
    self.byteCount = byteCount
  }
}
