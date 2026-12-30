import CloudKit
import Dependencies
import Foundation
import os

/// How the iCloud account of this device stands, for CloudKit.
public enum CloudAccountStatus: Equatable, Sendable {
  /// An account is signed in, and CloudKit may use it.
  case available
  /// No account is signed in.
  case signedOut
  /// Parental controls or a device policy keep CloudKit from the account.
  case restricted
  /// CloudKit could not say, or this build has no CloudKit.
  case notKnown

  /// The status that CloudKit gave.
  public init(_ status: CKAccountStatus) {
    switch status {
    case .available: self = .available
    case .noAccount: self = .signedOut
    case .restricted: self = .restricted
    case .couldNotDetermine, .temporarilyUnavailable: self = .notKnown
    @unknown default: self = .notKnown
    }
  }
}

/// The iCloud account, as CloudKit sees it.
///
/// A build without CloudKit, where `OrchardCloudKit` in `Info.plist` is not
/// `YES`, runs no CloudKit API: CloudKit ends an app that asks about a
/// container that its entitlements do not list. Its status is then always
/// ``CloudAccountStatus/notKnown``, and it reports no change.
public struct CloudAccountClient: Sendable {
  /// Whether this build has CloudKit: an applet that syncs starts its engine
  /// only then.
  public var isEnabledInThisBuild: @Sendable () -> Bool
  /// The account's status for the CloudKit container `container`.
  public var status: @Sendable (_ container: String) async -> CloudAccountStatus
  /// One element each time the account changes. Ask ``status`` again then.
  public var changes: @Sendable () -> AsyncStream<Void>

  public init(
    isEnabledInThisBuild: @escaping @Sendable () -> Bool,
    status: @escaping @Sendable (_ container: String) async -> CloudAccountStatus,
    changes: @escaping @Sendable () -> AsyncStream<Void>
  ) {
    self.isEnabledInThisBuild = isEnabledInThisBuild
    self.status = status
    self.changes = changes
  }
}

extension CloudAccountClient {
  /// The key in `Info.plist` that says whether the build has CloudKit.
  static let infoKey = "OrchardCloudKit"

  /// Whether `value`, the value of ``infoKey`` in `Info.plist`, turns
  /// CloudKit on. Only `YES` does: `NO`, another value, or no value at all
  /// keeps it off.
  static func isEnabled(infoValue value: Any?) -> Bool {
    switch value {
    case let text as String: text == "YES"
    case let flag as Bool: flag
    default: false
    }
  }

  /// The client of a build whose `Info.plist` has `infoValue` for
  /// ``infoKey``. It reaches CloudKit only through `cloudKit`, and only when
  /// that value turns CloudKit on.
  static func live(infoValue: Any?, cloudKit: CloudKitAccount) -> CloudAccountClient {
    let isEnabled = isEnabled(infoValue: infoValue)
    return CloudAccountClient(
      isEnabledInThisBuild: { isEnabled },
      status: { container in
        guard isEnabled else { return .notKnown }
        return await cloudKit.status(container)
      },
      changes: {
        guard isEnabled else { return AsyncStream { $0.finish() } }
        return cloudKit.changes()
      }
    )
  }
}

/// The CloudKit calls behind ``CloudAccountClient``, so a test can show that a
/// build without CloudKit makes none.
struct CloudKitAccount: Sendable {
  var status: @Sendable (_ container: String) async -> CloudAccountStatus
  var changes: @Sendable () -> AsyncStream<Void>

  /// CloudKit itself. A status that CloudKit cannot give is not known, and
  /// its error is logged, so a signing or container problem can be told apart.
  static var system: CloudKitAccount {
    CloudKitAccount(
      status: { container in
        do {
          return CloudAccountStatus(try await CKContainer(identifier: container).accountStatus())
        } catch {
          Logger(subsystem: StorageNames.bundleID, category: "_cloudAccount").error(
            "Could not read the iCloud account status of \(container, privacy: .public): \(String(describing: error), privacy: .public)"
          )
          return .notKnown
        }
      },
      changes: {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // Registered here, before the stream is returned, so no change between
        // the caller's read of the status and its first wait is lost.
        let observer = Observer(
          NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: nil) { _ in
            continuation.yield()
          }
        )
        continuation.onTermination = { _ in
          NotificationCenter.default.removeObserver(observer.token)
        }
        return stream
      }
    )
  }

  /// The token of a notification observer.
  ///
  /// `@unchecked Sendable` is safe: the box only reads its constant, and the
  /// only use of the token is `NotificationCenter.removeObserver(_:)`, which
  /// Apple documents as safe to call from any thread.
  private final class Observer: @unchecked Sendable {
    let token: any NSObjectProtocol

    init(_ token: any NSObjectProtocol) {
      self.token = token
    }
  }
}

extension CloudAccountClient: DependencyKey {
  /// Reads `OrchardCloudKit` from the app's `Info.plist`, then asks CloudKit
  /// only when it is `YES`.
  public static var liveValue: CloudAccountClient {
    live(infoValue: Bundle.main.object(forInfoDictionaryKey: infoKey), cloudKit: .system)
  }

  /// A build without CloudKit. A test that wants an account sets its own value.
  public static var testValue: CloudAccountClient {
    CloudAccountClient(
      isEnabledInThisBuild: { false },
      status: { _ in .notKnown },
      changes: { AsyncStream { $0.finish() } }
    )
  }
}

extension DependencyValues {
  /// The iCloud account of this device.
  public var cloudAccount: CloudAccountClient {
    get { self[CloudAccountClient.self] }
    set { self[CloudAccountClient.self] = newValue }
  }
}
