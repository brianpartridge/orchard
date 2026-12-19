import AppletKit
import Dependencies
import Foundation

/// Exports the whole sandbox directory of an applet as one zip.
///
/// It works in two steps, so that the step that reads the sandbox is short:
/// ``copySandbox(of:)`` copies the directory to a new folder in the temporary
/// root, and ``archive(_:)`` zips that copy. Neither step writes to the
/// sandbox, and the zip is made from the copy only. Nothing here needs the
/// applet, so a sandbox whose applet is not in this build exports too.
///
/// Each export gets its own folder, `tmp/Exports/<uuid>/`, which holds the copy
/// and the zip. Nothing here deletes a file: the system empties the temporary
/// folder.
public struct SandboxExporter: Sendable {
  public let roots: StorageRoots
  @Dependency(\.date.now) private var now
  @Dependency(\.timeZone) private var timeZone
  @Dependency(\.uuid) private var uuid

  /// Reads the date, the time zone and ids from the dependencies of the caller.
  public init(roots: StorageRoots) {
    self.roots = roots
  }

  /// Copies the whole sandbox of the applet `id`, with every file as it is,
  /// to a new folder in the temporary root.
  ///
  /// The caller makes sure that nothing writes to the sandbox until this
  /// returns. The shell resets the applet first.
  ///
  /// - Throws: ``SandboxExportError/nothingToExport`` when the applet has no
  ///   sandbox, ``SandboxExportError/linked`` when the sandbox or the
  ///   `Applets` folder is a symbolic link, or the error of the copy.
  public func copySandbox(of id: AppletID) throws -> SandboxCopy {
    let paths = AppletPaths(id: id, roots: roots)
    guard !paths.sandboxIsALink else { throw SandboxExportError.linked }
    guard FileManager.default.fileExists(atPath: paths.sandbox.path(percentEncoded: false)) else {
      throw SandboxExportError.nothingToExport
    }
    let madeAt = now
    let folder = try makeExportFolder()
    let copy = folder.appending(component: id.rawValue, directoryHint: .isDirectory)
    try FileManager.default.copyItem(at: paths.sandbox, to: copy)
    return SandboxCopy(
      id: id,
      directory: copy,
      madeAt: madeAt,
      archiveName: "\(id.rawValue)-\(madeAt.formatted(Quarantine.timestampStyle)).zip"
    )
  }

  /// Copies the quarantine entry `entry`, with its `data/`, its
  /// `reason.json` and every other file as it is, to a new folder in the
  /// temporary root.
  ///
  /// Only a move aside writes to an entry, and it makes a new one, so the
  /// caller needs to stop nothing first.
  ///
  /// - Throws: ``SandboxExportError/nothingToExport`` when the entry is not
  ///   there, ``SandboxExportError/linked`` when it, the applet's quarantine
  ///   folder or the `Quarantine` folder is a symbolic link, or the error of
  ///   the copy.
  ///
  /// It is SPI, so that no applet can copy another applet's quarantined data.
  @_spi(AppletHost) public func copyEntry(_ entry: QuarantineEntry) throws -> SandboxCopy {
    let paths = AppletPaths(id: entry.applet, roots: roots)
    guard !paths.quarantineIsALink, !isSymbolicLink(entry.url) else { throw SandboxExportError.linked }
    guard FileManager.default.fileExists(atPath: entry.url.path(percentEncoded: false)) else {
      throw SandboxExportError.nothingToExport
    }
    let madeAt = now
    let folder = try makeExportFolder()
    let copy = folder.appending(component: entry.applet.rawValue, directoryHint: .isDirectory)
    try FileManager.default.copyItem(at: entry.url, to: copy)
    return SandboxCopy(
      id: entry.applet,
      directory: copy,
      madeAt: madeAt,
      archiveName: "\(entry.applet.rawValue)-quarantine-\(entry.name).zip"
    )
  }

  /// Zips `copy` into one file beside it: `<id>-<timestamp>.zip` for a
  /// sandbox, `<id>-quarantine-<entry name>.zip` for a quarantine entry.
  /// Inside the zip, every file is below a folder named for the applet.
  ///
  /// - Returns: The zip.
  public func archive(_ copy: SandboxCopy) throws -> URL {
    let destination = copy.directory.deletingLastPathComponent().appending(component: copy.archiveName)
    try ZipWriter(timeZone: timeZone).zip(copy.directory, to: destination)
    return destination
  }

  /// Creates `tmp/Exports/<uuid>/`, the new folder of one export.
  private func makeExportFolder() throws -> URL {
    let folder = roots.temporary.appending(
      components: Self.exportsFolder,
      uuid().uuidString,
      directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// The folder in the temporary root that holds every export.
  static let exportsFolder = "Exports"
}

/// A copy of an applet's sandbox, made by ``SandboxExporter/copySandbox(of:)``,
/// or of a quarantine entry, made by ``SandboxExporter/copyEntry(_:)``.
public struct SandboxCopy: Equatable, Sendable {
  public let id: AppletID
  /// The copy, named for the applet.
  public let directory: URL
  /// When the copy was made.
  public let madeAt: Date
  /// The file name of the zip.
  let archiveName: String
}

public enum SandboxExportError: Error, Equatable, Sendable {
  /// The applet has no sandbox directory.
  case nothingToExport
  /// The sandbox or the quarantine entry, or a folder above it in
  /// `Applets` or `Quarantine`, is a symbolic link.
  case linked
}
