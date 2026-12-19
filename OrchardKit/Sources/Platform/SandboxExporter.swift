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
  @Dependency(\.uuid) private var uuid

  /// Reads the date and ids from the dependencies of the caller.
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
    let folder = roots.temporary.appending(
      components: Self.exportsFolder,
      uuid().uuidString,
      directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let copy = folder.appending(component: id.rawValue, directoryHint: .isDirectory)
    try FileManager.default.copyItem(at: paths.sandbox, to: copy)
    return SandboxCopy(id: id, directory: copy, madeAt: madeAt)
  }

  /// Zips `copy` into one file beside it, `<id>-<timestamp>.zip`. Inside the
  /// zip, every file is below a folder named for the applet.
  ///
  /// - Returns: The zip.
  public func archive(_ copy: SandboxCopy) throws -> URL {
    let name = "\(copy.id.rawValue)-\(copy.madeAt.formatted(Quarantine.timestampStyle)).zip"
    let destination = copy.directory.deletingLastPathComponent().appending(component: name)
    var coordinationError: NSError?
    var result: Result<URL, any Error> = .failure(SandboxExportError.noArchive)
    // With `.forUploading`, the coordinator zips a directory into a file of
    // its own, which exists only until the accessor returns.
    NSFileCoordinator().coordinate(
      readingItemAt: copy.directory,
      options: .forUploading,
      error: &coordinationError
    ) { zip in
      result = Result {
        try FileManager.default.copyItem(at: zip, to: destination)
        return destination
      }
    }
    if let coordinationError { throw coordinationError }
    return try result.get()
  }

  /// The folder in the temporary root that holds every export.
  static let exportsFolder = "Exports"
}

/// A copy of an applet's sandbox, made by ``SandboxExporter/copySandbox(of:)``.
public struct SandboxCopy: Equatable, Sendable {
  public let id: AppletID
  /// The copy of the sandbox directory, named for the applet.
  public let directory: URL
  /// When the copy was made. The zip's name has it.
  public let madeAt: Date
}

public enum SandboxExportError: Error, Equatable, Sendable {
  /// The applet has no sandbox directory.
  case nothingToExport
  /// The sandbox, or the `Applets` folder above it, is a symbolic link.
  case linked
  /// The coordinator gave no zip.
  case noArchive
}
