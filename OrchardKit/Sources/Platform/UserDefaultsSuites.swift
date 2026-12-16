import AppletKit
import Dependencies
import Foundation

/// Opens the `UserDefaults` suite of an applet.
///
/// The shell gives the suite to ``KeyValueStore`` and to Sharing's
/// `defaultAppStorage`, so both land in the same place.
public struct UserDefaultsSuites: Sendable {
  private let open: @Sendable (_ name: String) -> UserDefaults

  /// - Parameter open: Returns the suite with the given name.
  public init(open: @escaping @Sendable (_ name: String) -> UserDefaults) {
    self.open = open
  }

  /// The suite `net.brianpartridge.orchard.applet.<id>`.
  public func defaults(for id: AppletID) -> UserDefaults {
    open(StorageNames.applet(id))
  }

  /// The real suites of this device.
  public static var system: UserDefaultsSuites {
    UserDefaultsSuites { name in
      // `init(suiteName:)` fails only for the app's own bundle id and the global
      // domain. An applet's suite name is neither.
      guard let defaults = UserDefaults(suiteName: name) else {
        preconditionFailure("\(name) is not a valid suite name")
      }
      return defaults
    }
  }

  /// Suites kept in files below `directory`, so a test never reaches the
  /// device's real settings.
  public static func temporary(in directory: URL) -> UserDefaultsSuites {
    UserDefaultsSuites { name in
      let path = directory.appending(component: name).path(percentEncoded: false)
      guard let defaults = UserDefaults(suiteName: path) else {
        preconditionFailure("\(path) is not a valid suite name")
      }
      return defaults
    }
  }
}

extension UserDefaultsSuites: DependencyKey {
  public static var liveValue: UserDefaultsSuites { .system }

  /// Suites in a new temporary directory for each test.
  public static var testValue: UserDefaultsSuites {
    .temporary(in: URL.temporaryDirectory.appending(path: "OrchardTests-\(UUID().uuidString)"))
  }
}

extension DependencyValues {
  public var userDefaultsSuites: UserDefaultsSuites {
    get { self[UserDefaultsSuites.self] }
    set { self[UserDefaultsSuites.self] = newValue }
  }
}
