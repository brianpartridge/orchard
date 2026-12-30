import Dependencies
import Foundation

/// File access for one applet, rooted at its sandbox directory.
///
/// Every path is relative to the sandbox, with `/` between folders. An absolute
/// path, a `..` component, a NUL character or a symbolic link anywhere on the path throws
/// ``AppletFilesError/outsideSandbox(_:)``, so no path leaves the sandbox.
/// A file is never written in place: a write goes to a scratch file that is
/// renamed over the old file in one step, so a crash leaves the old file or the
/// new one. No copy of the old file is kept.
public struct AppletFiles: Sendable {
  private var _read: @Sendable (_ path: String) throws -> Data
  private var _write: @Sendable (_ data: Data, _ path: String) throws -> Void
  private var _move: @Sendable (_ source: String, _ destination: String) throws -> Void
  private var _list: @Sendable (_ directory: String) throws -> [String]
  private var _moveAside: @Sendable (_ path: String, _ reason: String) throws -> Void
  private var _url: @Sendable (_ path: String) throws -> URL

  public init(
    read: @escaping @Sendable (_ path: String) throws -> Data,
    write: @escaping @Sendable (_ data: Data, _ path: String) throws -> Void,
    move: @escaping @Sendable (_ source: String, _ destination: String) throws -> Void,
    list: @escaping @Sendable (_ directory: String) throws -> [String],
    moveAside: @escaping @Sendable (_ path: String, _ reason: String) throws -> Void,
    url: @escaping @Sendable (_ path: String) throws -> URL
  ) {
    self._read = read
    self._write = write
    self._move = move
    self._list = list
    self._moveAside = moveAside
    self._url = url
  }

  /// The contents of the file at `path`.
  public func read(_ path: String) throws -> Data {
    try _read(path)
  }

  /// Writes `data` to `path`, making the folders on the way. The new file
  /// replaces an existing one in one step.
  public func write(_ data: Data, to path: String) throws {
    try _write(data, path)
  }

  /// Renames the file at `source` to `destination` in one step, making the
  /// folders on the way. The file that was at `destination` is replaced and
  /// not kept, as with ``write(_:to:)``. A move that fails changes nothing at
  /// either path.
  public func move(_ source: String, over destination: String) throws {
    try _move(source, destination)
  }

  /// The paths of the items in `directory`, sorted, each relative to the
  /// sandbox. The empty path lists the sandbox itself.
  public func list(_ directory: String = "") throws -> [String] {
    try _list(directory)
  }

  /// Moves the file or folder at `path` to quarantine. This is how an applet
  /// removes a file.
  public func moveAside(_ path: String, reason: String) throws {
    try _moveAside(path, reason)
  }

  /// A file URL inside the sandbox, for a library that needs a path, such as
  /// SQLite. The folders on the way exist when this returns.
  public func url(for path: String) throws -> URL {
    try _url(path)
  }
}

public enum AppletFilesError: Error, Equatable, Sendable {
  /// The path is absolute, climbs with `..`, or passes a symbolic link.
  case outsideSandbox(String)
  /// The path names no item, such as `""` or `.`, where an item is needed.
  case emptyPath
  /// A write needs a file, and the path is a folder.
  case notAFile(String)
  /// Nothing set up the files for an applet in this dependency scope.
  case notScoped
}

extension AppletFiles {
  /// The files of the applet at `paths`.
  ///
  /// Moves to quarantine take their timestamp from `\.date`, and scratch files
  /// and quarantine names their ids from `\.uuid`, both as they are here.
  public static func live(paths: AppletPaths) -> AppletFiles {
    let files = LiveAppletFiles(paths: paths)
    return AppletFiles(
      read: { try files.read($0) },
      write: { try files.write($0, to: $1) },
      move: { try files.move($0, over: $1) },
      list: { try files.list($0) },
      moveAside: { try files.moveAside($0, reason: $1) },
      url: { try files.url(for: $0) }
    )
  }

  /// Files that belong to no applet. Every call reports an issue and throws.
  public static var unscoped: AppletFiles {
    @Sendable func fail<Value>() throws -> Value {
      reportIssue("AppletFiles was used outside an applet's dependency scope.")
      throw AppletFilesError.notScoped
    }
    return AppletFiles(
      read: { _ in try fail() },
      write: { _, _ in try fail() },
      move: { _, _ in try fail() },
      list: { _ in try fail() },
      moveAside: { _, _ in try fail() },
      url: { _ in try fail() }
    )
  }
}

extension AppletFiles: DependencyKey {
  /// The shell sets the real value in each applet's scope.
  public static var liveValue: AppletFiles { .unscoped }
  public static var testValue: AppletFiles { .unscoped }
}

extension DependencyValues {
  public var appletFiles: AppletFiles {
    get { self[AppletFiles.self] }
    set { self[AppletFiles.self] = newValue }
  }
}

private struct LiveAppletFiles: Sendable {
  let paths: AppletPaths
  let quarantine: Quarantine
  @Dependency(\.uuid) var uuid

  init(paths: AppletPaths) {
    self.paths = paths
    self.quarantine = Quarantine(paths: paths)
  }

  func read(_ path: String) throws -> Data {
    try Data(contentsOf: url(of: components(of: path)))
  }

  func write(_ data: Data, to path: String) throws {
    let components = try components(of: path)
    let destination = url(of: components)
    if isDirectory(destination) { throw AppletFilesError.notAFile(path) }
    try FileManager.default.createDirectory(
      at: destination.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(at: paths.scratch, withIntermediateDirectories: true)
    let scratch = paths.scratch.appending(component: "write-\(uuid().uuidString)")
    try data.write(to: scratch, options: .withoutOverwriting)
    try synchronize(scratch)
    try replace(destination, with: scratch)
  }

  func move(_ source: String, over destination: String) throws {
    let sourceURL = try url(of: components(of: source))
    let destinationURL = try url(of: components(of: destination))
    if isDirectory(sourceURL) { throw AppletFilesError.notAFile(source) }
    if isDirectory(destinationURL) { throw AppletFilesError.notAFile(destination) }
    // No folders for a file that is not there.
    guard FileManager.default.fileExists(atPath: sourceURL.path(percentEncoded: false)) else {
      throw POSIXError(.ENOENT)
    }
    try FileManager.default.createDirectory(
      at: destinationURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try replace(destinationURL, with: sourceURL)
  }

  /// Flushes the file at `url` to storage, so a crash after the rename cannot
  /// leave an empty file at the path.
  private func synchronize(_ url: URL) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.synchronize()
  }

  /// Renames `source` over `destination` in one step, with `rename(2)`. The
  /// path holds the old file or the new one at every moment. A failed rename
  /// changes nothing at `destination`.
  private func replace(_ destination: URL, with source: URL) throws {
    guard rename(source.path(percentEncoded: false), destination.path(percentEncoded: false)) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
  }

  func list(_ directory: String) throws -> [String] {
    let components = try components(of: directory, allowingSandbox: true)
    let names = try FileManager.default.contentsOfDirectory(
      atPath: url(of: components).path(percentEncoded: false)
    )
    return names.sorted().map { (components + [$0]).joined(separator: "/") }
  }

  func moveAside(_ path: String, reason: String) throws {
    try quarantine.moveItem(components(of: path), reason: reason)
  }

  func url(for path: String) throws -> URL {
    let url = try url(of: components(of: path))
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    return url
  }

  /// The checked components of `path`, below the sandbox.
  private func components(of path: String, allowingSandbox: Bool = false) throws -> [String] {
    guard !path.hasPrefix("/") else { throw AppletFilesError.outsideSandbox(path) }
    // C calls end a path at a NUL, so "..\0" would reach the parent of the sandbox.
    guard !path.utf8.contains(0) else { throw AppletFilesError.outsideSandbox(path) }
    let components = path.split(separator: "/").map(String.init).filter { $0 != "." }
    guard !components.contains("..") else { throw AppletFilesError.outsideSandbox(path) }
    guard allowingSandbox || !components.isEmpty else { throw AppletFilesError.emptyPath }
    guard !paths.sandboxIsALink else { throw AppletFilesError.outsideSandbox(path) }
    var url = paths.sandbox
    for component in components {
      url.append(component: component)
      if isSymbolicLink(url) { throw AppletFilesError.outsideSandbox(path) }
    }
    return components
  }

  private func url(of components: [String]) -> URL {
    components.reduce(paths.sandbox) { $0.appending(component: $1) }
  }

  private func isDirectory(_ url: URL) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
      && isDirectory.boolValue
  }
}
