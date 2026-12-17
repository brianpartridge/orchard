import Foundation

/// The build products of one worktree: the folder `builds/<worktree>` that `make` fills, and
/// fills again when it is not there. Brian approved their deletion in #77. This is the only
/// code of pear that deletes files, and it deletes nothing else.
///
/// Every worker can write in `builds`, so a worker can put a link or a file in place of a
/// folder at any time. pear first moves the folder to `state/deleting`, where no worker can
/// write, and checks it there. A rename moves a link itself, never what it leads to.
struct BuildProducts {
  enum Problem: Error, Equatable, CustomStringConvertible {
    case notAFolder(String)
    case notMovedBack(String)
    case notDeleted(String, reason: String)

    var description: String {
      switch self {
      case .notAFolder(let path):
        "\(path) is not a folder, or a link is in its path, so pear leaves it alone."
      case .notMovedBack(let path):
        "\(path) became a link or a file while pear moved it, and pear could not move it back."
      case .notDeleted(let path, let reason):
        "pear moved the folder to \(path), but could not delete all of it there: \(reason)"
      }
    }
  }

  var folder: PearFolder

  /// The folder of one worktree in `builds`, for the messages.
  static func path(_ name: String) -> String { "builds/\(name)" }

  /// The entries of `builds`, in order. Nothing when it is not there. It reads the folder
  /// through the descriptor that `open` checked, so a link in place of `builds` is an error
  /// and pear never lists the folder that it leads to.
  func names() throws -> [String] {
    guard let builds = try open(folder.builds) else { return [] }
    // `closedir` closes the descriptor too.
    guard let listing = fdopendir(builds) else {
      let error = POSIXError.last
      close(builds)
      throw error
    }
    defer { closedir(listing) }
    var names: [String] = []
    while true {
      // `readdir` gives nothing both at the end and on an error; only an error sets `errno`.
      errno = 0
      guard let entry = readdir(listing) else {
        if errno != 0 { throw POSIXError.last }
        break
      }
      let length = Int(entry.pointee.d_namlen)
      let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes in
        String(decoding: bytes.prefix(length), as: UTF8.self)
      }
      if name != "." && name != ".." { names.append(name) }
    }
    return names.sorted()
  }

  /// Deletes `builds/<name>`. A link or a file there stays.
  ///
  /// - Parameter name: The name of a worktree. It is one path component.
  /// - Returns: The bytes that the deletion gave back, or nothing when no folder was there.
  func delete(_ name: String) throws -> Int64? {
    precondition(!name.isEmpty && !name.contains("/") && !name.hasPrefix("."))
    guard let builds = try open(folder.builds) else { return nil }
    defer { close(builds) }
    switch try kind(of: name, in: builds) {
    case nil: return nil
    case S_IFDIR?: break
    default: throw Problem.notAFolder(Self.path(name))
    }
    try FileManager.default.createDirectory(at: deleting, withIntermediateDirectories: true)
    guard let trash = try open(deleting) else { throw Problem.notAFolder(deleting.path) }
    defer { close(trash) }
    let moved = "\(name)-\(UUID().uuidString)"
    guard renameatx_np(builds, name, trash, moved, UInt32(RENAME_EXCL)) == 0 else { throw POSIXError.last }
    // A worker can have put a link there after the first check.
    guard try kind(of: moved, in: trash) == S_IFDIR else {
      guard renameatx_np(trash, moved, builds, name, UInt32(RENAME_EXCL)) == 0 else {
        throw Problem.notMovedBack(deleting.appending(path: moved).path)
      }
      throw Problem.notAFolder(Self.path(name))
    }
    let url = deleting.appending(path: moved)
    let size = allocatedSize(of: url)
    do {
      // `removeItem` deletes a link inside the folder, never what it leads to.
      try FileManager.default.removeItem(at: url)
    } catch {
      // No later tick looks in `state/deleting`, so the message names what is left.
      throw Problem.notDeleted(url.path, reason: "\(error)")
    }
    return size
  }

  /// Where pear deletes the folders. No worker can write here.
  private var deleting: URL { folder.root.appending(path: "state/deleting") }

  /// Opens a folder. Nothing when it is not there. A link anywhere in the path is an error.
  private func open(_ url: URL) throws -> Int32? {
    let descriptor = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
    guard descriptor < 0 else { return descriptor }
    let error = POSIXError.last
    switch error.code {
    case .ENOENT: return nil
    case .ELOOP, .ENOTDIR: throw Problem.notAFolder(url.path)
    default: throw error
    }
  }

  /// The file type of an entry of a folder, without following a link. Nothing when no
  /// entry has the name.
  private func kind(of name: String, in folder: Int32) throws -> mode_t? {
    var info = stat()
    guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
      let error = POSIXError.last
      if error.code == .ENOENT { return nil }
      throw error
    }
    return info.st_mode & S_IFMT
  }

  /// The disk space of the files in a folder. The enumerator does not follow links.
  private func allocatedSize(of url: URL) -> Int64 {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey]
    guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else {
      return 0
    }
    var size: Int64 = 0
    for case let file as URL in files {
      guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else {
        continue
      }
      size += Int64(values.totalFileAllocatedSize ?? 0)
    }
    return size
  }
}
