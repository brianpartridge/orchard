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
  private let domainName: @Sendable (_ name: String) -> String
  /// The suites opened so far, by name. Sharing needs one object for each
  /// suite, or `@Shared(.appStorage)` misses changes, so an applet that opens
  /// again after a reset gets the object it had. `UserDefaults` is not marked
  /// `Sendable`, but Apple documents it as thread-safe, so it may cross threads.
  private let opened = LockIsolated<[String: UncheckedSendable<UserDefaults>]>([:])

  /// - Parameters:
  ///   - open: Returns the suite with the given name. It is called once for
  ///     each name.
  ///   - domainName: The name that `open` gave `UserDefaults(suiteName:)`
  ///     for the suite with the given name. By default the name itself.
  init(
    open: @escaping @Sendable (_ name: String) -> UserDefaults,
    domainName: @escaping @Sendable (_ name: String) -> String = { $0 }
  ) {
    self.open = open
    self.domainName = domainName
  }

  /// The suite `net.brianpartridge.orchard.applet.<id>`, the same object each time.
  func defaults(for id: AppletID) -> UserDefaults {
    defaults(named: StorageNames.applet(id))
  }

  /// Every value that the suite of `id` stores itself, by key. Unlike
  /// `dictionaryRepresentation()`, it has none of the global or registered
  /// values that the suite also shows.
  func storedValues(for id: AppletID) -> [String: Any] {
    let name = StorageNames.applet(id)
    return defaults(named: name).persistentDomain(forName: domainName(name)) ?? [:]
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
    let path: @Sendable (String) -> String = { name in
      directory.appending(component: name).path(percentEncoded: false)
    }
    return UserDefaultsSuites(
      open: { name in
        guard let defaults = UserDefaults(suiteName: path(name)) else {
          preconditionFailure("\(path(name)) is not a valid suite name")
        }
        return defaults
      },
      domainName: path
    )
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
