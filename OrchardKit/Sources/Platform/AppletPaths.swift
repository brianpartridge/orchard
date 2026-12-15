import AppletKit
import Foundation

/// The directories that belong to one applet, inside the storage roots.
///
/// An applet id allows only lowercase letters, digits and hyphens, so two
/// applets never share a directory and an id never climbs out of a root.
public struct AppletPaths: Equatable, Sendable {
  public let id: AppletID
  /// `Application Support/Applets/<id>/`: the applet's sandbox, where its data lives.
  public let sandbox: URL
  /// `Caches/Applets/<id>/`: data the applet can make again.
  public let caches: URL
  /// `tmp/Applets/<id>/`: scratch files, such as a write before it moves into place.
  public let scratch: URL
  /// `Application Support/Quarantine/<id>/`: data moved aside, one folder per move.
  public let quarantine: URL

  public init(id: AppletID, roots: StorageRoots) {
    self.id = id
    self.sandbox = roots.applicationSupport.appending(
      components: "Applets",
      id.rawValue,
      directoryHint: .isDirectory
    )
    self.caches = roots.caches.appending(components: "Applets", id.rawValue, directoryHint: .isDirectory)
    self.scratch = roots.temporary.appending(components: "Applets", id.rawValue, directoryHint: .isDirectory)
    self.quarantine = roots.applicationSupport.appending(
      components: "Quarantine",
      id.rawValue,
      directoryHint: .isDirectory
    )
  }
}
