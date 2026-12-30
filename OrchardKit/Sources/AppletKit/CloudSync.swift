extension AppletManifest {
  /// The start of every applet's CloudKit container.
  static let cloudContainerPrefix = "iCloud.net.brianpartridge.orchard"

  /// The one container that the applet `id` may sync with:
  /// `iCloud.net.brianpartridge.orchard.<id>`.
  public static func cloudContainer(for id: AppletID) -> String {
    "\(cloudContainerPrefix).\(id.rawValue)"
  }

  /// The containers of the applet's `.cloudSync` capabilities, in their order.
  /// A valid manifest has at most one.
  public var cloudContainers: [String] {
    capabilities.compactMap { capability in
      guard case .cloudSync(let container) = capability else { return nil }
      return container
    }
  }

  /// Whether the applet syncs its data with iCloud.
  public var syncsWithICloud: Bool {
    !cloudContainers.isEmpty
  }

  /// The rules of `.cloudSync` and `cloudCopyNote` that `manifest` breaks. A
  /// repeated `.cloudSync` is named once.
  static func cloudSyncViolations(of manifest: AppletManifest) -> [Violation] {
    var violations: [Violation] = []
    let containers = manifest.cloudContainers
    let expected = cloudContainer(for: manifest.id)
    for container in containers where container != expected {
      violations.append(.badContainer(manifest.id, container))
    }
    if containers.count > 1 {
      violations.append(.repeatedCloudSync(manifest.id))
    }
    switch (containers.isEmpty, manifest.cloudCopyNote == nil) {
    case (false, true):
      violations.append(.missingCloudCopyNote(manifest.id))
    case (true, false):
      violations.append(.cloudCopyNoteWithoutSync(manifest.id))
    default:
      break
    }
    return violations
  }
}

/// How an applet's sync with iCloud stands, as the applet last reported it
/// through `AppletContext.setSyncStatus(_:)`.
///
/// The shell saves it, so a build can read a status that a newer build wrote:
/// that reads as `unknown`, and is saved again unchanged.
public enum AppletSyncStatus: StoredEnum {
  /// The last sync ended with no error.
  case upToDate
  /// The applet sends or fetches changes now. The shell never saves it.
  case syncing
  /// The last sync could not reach iCloud: no network, no account, or iCloud
  /// asked to wait.
  case waitingForICloud
  /// The applet cannot sync, for this reason.
  case failed(SyncProblem)
  /// A status from a newer build.
  case unknown(String)

  public static let allCases: [AppletSyncStatus] =
    [.upToDate, .syncing, .waitingForICloud] + SyncProblem.allCases.map(AppletSyncStatus.failed)

  /// A status from a newer build claims neither success nor an error.
  public static let fallback: AppletSyncStatus = .waitingForICloud

  public var rawValue: String {
    switch self {
    case .upToDate: "upToDate"
    case .syncing: "syncing"
    case .waitingForICloud: "waitingForICloud"
    case .failed(let problem): "failed.\(problem.rawValue)"
    case .unknown(let text): text
    }
  }
}

/// Why an applet cannot sync.
public enum SyncProblem: String, CaseIterable, Hashable, Sendable {
  /// The user's iCloud storage is full.
  case iCloudFull
  /// The sync engine did not start. The data on this device is safe.
  case couldNotStart
  /// The applet's data did not open, so nothing syncs.
  case dataUnavailable
  /// The last sync failed for another reason. The applet tries again the next
  /// time it opens.
  case couldNotSync
}
