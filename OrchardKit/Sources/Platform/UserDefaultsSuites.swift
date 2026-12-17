import AppletKit
import Dependencies
import Foundation

/// Opens the `UserDefaults` suite of an applet.
///
/// The shell gives the suite to ``KeyValueStore`` and to Sharing's
/// `defaultAppStorage`, so both land in the same place. It is internal, so an
/// applet cannot open another applet's suite.
struct UserDefaultsSuites: Sendable {
  private let open: @Sendable (_ name: String) -> UserDefaults
  /// The suites opened so far, by name. Sharing needs one object for each
  /// suite, or `@Shared(.appStorage)` misses changes, so an applet that opens
  /// again after a reset gets the object it had. `UserDefaults` is not marked
  /// `Sendable`, but Apple documents it as thread-safe, so it may cross threads.
  private let opened = LockIsolated<[String: UncheckedSendable<UserDefaults>]>([:])

  /// - Parameter open: Returns the suite with the given name. It is called
  ///   once for each name.
  init(open: @escaping @Sendable (_ name: String) -> UserDefaults) {
    self.open = open
  }

  /// The suite `net.brianpartridge.orchard.applet.<id>`, the same object each time.
  func defaults(for id: AppletID) -> UserDefaults {
    defaults(named: StorageNames.applet(id))
  }

  /// The suite `name`, the same object each time.
  func defaults(named name: String) -> UserDefaults {
    opened.withValue { opened in
      if let defaults = opened[name] { return defaults }
      let defaults = UncheckedSendable(open(name))
      opened[name] = defaults
      return defaults
    }.value
  }

  /// The real suites of this device.
  static var system: UserDefaultsSuites {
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
  static func temporary(in directory: URL) -> UserDefaultsSuites {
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
  static var liveValue: UserDefaultsSuites { .system }

  /// Suites in a new temporary directory for each test.
  static var testValue: UserDefaultsSuites {
    .temporary(in: URL.temporaryDirectory.appending(path: "OrchardTests-\(UUID().uuidString)"))
  }
}

extension DependencyValues {
  var userDefaultsSuites: UserDefaultsSuites {
    get { self[UserDefaultsSuites.self] }
    set { self[UserDefaultsSuites.self] = newValue }
  }
}
