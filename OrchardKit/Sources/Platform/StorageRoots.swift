import Dependencies
import Foundation

/// The directories that hold everything Orchard stores.
///
/// Each applet gets its own directory inside them. Nothing here creates a
/// directory: the shell does that when an applet opens.
public struct StorageRoots: Equatable, Sendable {
  /// User data. Device backups include it.
  public var applicationSupport: URL
  /// Data that Orchard can make again. The system may remove it.
  public var caches: URL
  /// Scratch files.
  public var temporary: URL

  public init(applicationSupport: URL, caches: URL, temporary: URL) {
    self.applicationSupport = applicationSupport
    self.caches = caches
    self.temporary = temporary
  }
}

extension StorageRoots: DependencyKey {
  public static var liveValue: StorageRoots {
    StorageRoots(
      applicationSupport: .applicationSupportDirectory,
      caches: .cachesDirectory,
      temporary: .temporaryDirectory
    )
  }

  /// A new temporary directory for each test, so a test never reaches real data.
  /// All cases of a parameterized test share one. If they write files, set
  /// `storageRoots` in each case.
  public static var testValue: StorageRoots {
    let root = URL.temporaryDirectory.appending(
      path: "OrchardTests-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    return StorageRoots(
      applicationSupport: root.appending(path: "Application Support", directoryHint: .isDirectory),
      caches: root.appending(path: "Caches", directoryHint: .isDirectory),
      temporary: root.appending(path: "tmp", directoryHint: .isDirectory)
    )
  }
}

extension DependencyValues {
  public var storageRoots: StorageRoots {
    get { self[StorageRoots.self] }
    set { self[StorageRoots.self] = newValue }
  }
}
