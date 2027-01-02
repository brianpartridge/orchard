import ComposableArchitecture
import Foundation

/// The snapshot files that the user picks, and the version that an export
/// writes in them.
///
/// A file that the user picks is not the applet's storage, so this client is
/// not in `Platform`. The applet reads the file once and keeps no copy.
@DependencyClient
struct SnapshotFilesClient: Sendable {
  /// The bytes of the file at `url`, which the user picked. The read starts
  /// and stops security-scoped access around itself.
  var read: @Sendable (_ url: URL) async throws -> Data
  /// The app's version, as "<version> (<build>)", with "?" for a missing part.
  var appVersion: @Sendable () -> String = { "?" }
}

extension SnapshotFilesClient: DependencyKey {
  static var liveValue: SnapshotFilesClient {
    SnapshotFilesClient(
      read: { url in
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
          if isScoped { url.stopAccessingSecurityScopedResource() }
        }
        return try Data(contentsOf: url)
      },
      appVersion: {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
      }
    )
  }

  static let testValue = SnapshotFilesClient()
}

extension DependencyValues {
  var snapshotFiles: SnapshotFilesClient {
    get { self[SnapshotFilesClient.self] }
    set { self[SnapshotFilesClient.self] = newValue }
  }
}
