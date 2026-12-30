import SwiftUI

/// Everything the shell knows about an applet before it opens it.
public struct AppletManifest: Sendable {
  public var id: AppletID
  /// The name on the applet's tile.
  public var displayName: LocalizedStringResource
  /// The SF Symbol on the applet's tile.
  public var symbol: String
  public var tint: Color
  public var capabilities: [AppletCapability]
  /// The launcher hides the applet on a platform that is not here.
  public var platforms: Set<AppletPlatform>
  public var visibility: AppletVisibility
  /// What comes back from iCloud after the user moves the applet's data
  /// aside, for the confirmation in Settings, Data. Every applet with
  /// `.cloudSync` has one, and no other applet does.
  public var cloudCopyNote: LocalizedStringResource?

  public init(
    id: AppletID,
    displayName: LocalizedStringResource,
    symbol: String,
    tint: Color,
    capabilities: [AppletCapability] = [],
    platforms: Set<AppletPlatform> = Set(AppletPlatform.allCases),
    visibility: AppletVisibility = .visible,
    cloudCopyNote: LocalizedStringResource? = nil
  ) {
    self.id = id
    self.displayName = displayName
    self.symbol = symbol
    self.tint = tint
    self.capabilities = capabilities
    self.platforms = platforms
    self.visibility = visibility
    self.cloudCopyNote = cloudCopyNote
  }

  /// How many pending local notifications the applet may keep. With no
  /// notification capability, it is 0.
  public var notificationBudget: Int {
    capabilities.reduce(0) { total, capability in
      guard case .localNotifications(let budget) = capability else { return total }
      return total + budget
    }
  }
}

/// A system service that an applet must declare before the shell lets it use it.
public enum AppletCapability: Hashable, Sendable {
  /// Up to `budget` pending local notifications at a time.
  case localNotifications(budget: Int)
  /// A background refresh task named `net.brianpartridge.orchard.<id>.<task>`.
  /// The whole app may have at most `AppletManifest.refreshTaskLimit` of them.
  case backgroundRefresh(task: String)
  /// The applet syncs its data with the CloudKit container `container`,
  /// which is `iCloud.net.brianpartridge.orchard.<id>`. An applet has at most
  /// one.
  case cloudSync(container: String)
}

public enum AppletPlatform: Hashable, Sendable, CaseIterable {
  case iPhone
  case iPad
  case mac
}

/// A hidden applet is not on the launcher, but keeps its data and its links.
public enum AppletVisibility: Hashable, Sendable {
  case visible
  case hidden
}

extension AppletManifest {
  /// iOS keeps at most this many pending local notifications for the whole app,
  /// and silently drops the rest. Every applet shares them.
  public static let notificationLimit = 64

  /// The system's background task scheduler keeps at most this many pending app
  /// refresh requests for the whole app, and refuses the rest. Every applet
  /// shares them.
  public static let refreshTaskLimit = 1

  /// A rule that a set of manifests breaks.
  public enum Violation: Hashable, Sendable {
    case badID(String)
    case repeatedID(AppletID)
    case negativeNotificationBudget(AppletID)
    /// The budgets of every applet add up to more than `notificationLimit`.
    case notificationBudgetsOverLimit(total: Int)
    /// A background task name that breaks the rule for applet ids.
    case badTaskName(AppletID, String)
    /// An applet names the same background task twice. The system ends the
    /// app when a task registers a second time.
    case repeatedTask(AppletID, String)
    /// Every applet together names more background tasks than
    /// `refreshTaskLimit`. The system would never run the extra ones.
    case refreshTasksOverLimit(total: Int)
    /// A `.cloudSync` container that is not
    /// `iCloud.net.brianpartridge.orchard.<id>`. Each applet keeps its data
    /// in its own container.
    case badContainer(AppletID, String)
    /// An applet declares `.cloudSync` more than once.
    case repeatedCloudSync(AppletID)
    /// An applet syncs, and has no `cloudCopyNote` for the move-aside
    /// confirmation.
    case missingCloudCopyNote(AppletID)
    /// An applet has a `cloudCopyNote`, and does not sync.
    case cloudCopyNoteWithoutSync(AppletID)
  }

  /// Every rule that `manifests` break together, in the order of the manifests.
  /// A repeated id, or a task repeated in one applet, is named once.
  public static func violations(in manifests: [AppletManifest]) -> [Violation] {
    var violations: [Violation] = []
    var seen: Set<AppletID> = []
    var repeated: Set<AppletID> = []
    var total = 0
    var identifiers: Set<String> = []
    for manifest in manifests {
      if AppletID(rawValue: manifest.id.rawValue) == nil {
        violations.append(.badID(manifest.id.rawValue))
      }
      if !seen.insert(manifest.id).inserted, repeated.insert(manifest.id).inserted {
        violations.append(.repeatedID(manifest.id))
      }
      let budget = manifest.notificationBudget
      if budget < 0 {
        violations.append(.negativeNotificationBudget(manifest.id))
      } else {
        total += budget
      }
      var tasks: Set<String> = []
      var repeatedTasks: Set<String> = []
      for task in manifest.backgroundTasks {
        if !isValidTaskName(task) {
          violations.append(.badTaskName(manifest.id, task))
        }
        if !tasks.insert(task).inserted, repeatedTasks.insert(task).inserted {
          violations.append(.repeatedTask(manifest.id, task))
        }
        identifiers.insert(manifest.backgroundTaskIdentifier(task))
      }
      violations += cloudSyncViolations(of: manifest)
    }
    if total > notificationLimit {
      violations.append(.notificationBudgetsOverLimit(total: total))
    }
    if identifiers.count > refreshTaskLimit {
      violations.append(.refreshTasksOverLimit(total: identifiers.count))
    }
    return violations
  }
}
