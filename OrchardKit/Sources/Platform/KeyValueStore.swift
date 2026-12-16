import AppletKit
import Dependencies
import Foundation

/// `Codable` values in one applet's `UserDefaults` suite.
///
/// Each value is stored as JSON under its key. Use versioned keys, such as
/// `settings.v1`. A stored value that no longer decodes is never lost: it moves
/// to `__quarantine.<key>.<timestamp>` in the same suite, and the caller gets
/// the default.
public struct KeyValueStore: Sendable {
  /// `nil` outside an applet's dependency scope. `UserDefaults` is not marked
  /// `Sendable`, but Apple documents it as thread-safe, so it may cross threads.
  private let suite: UncheckedSendable<UserDefaults>?
  private var defaults: UserDefaults? { suite?.value }
  @Dependency(\.date.now) private var now
  @Dependency(\.uuid) private var uuid

  /// The values in `defaults`.
  ///
  /// Moves aside take their timestamp from `\.date` and, when two meet in one
  /// second, a short id from `\.uuid`, both as they are here.
  public init(defaults: UserDefaults) {
    self.suite = UncheckedSendable(defaults)
  }

  private init() {
    self.suite = nil
  }

  /// The values of the applet `id`, in its suite from `suites`.
  public static func live(id: AppletID, suites: UserDefaultsSuites) -> KeyValueStore {
    KeyValueStore(defaults: suites.defaults(for: id))
  }

  /// A store that belongs to no applet. Every call reports an issue. Reads
  /// give the default, and writes throw.
  public static var unscoped: KeyValueStore { KeyValueStore() }

  /// The value under `key`, or `defaultValue` when there is none or it does
  /// not decode. A value that does not decode moves aside first.
  public func value<Value: Codable>(forKey key: String, default defaultValue: Value) -> Value {
    guard let defaults = scoped() else { return defaultValue }
    guard let raw = defaults.object(forKey: key) else { return defaultValue }
    guard let value = decode(Value.self, from: raw) else {
      // When no quarantine key is free, the value stays under `key`, so it is kept either way.
      try? moveAside(raw, from: key, in: defaults)
      return defaultValue
    }
    return value
  }

  /// Stores `value` under `key`. An old value that does not decode as `Value`
  /// moves aside first, so a write never replaces data that a reader could not see.
  public func set<Value: Codable>(_ value: Value, forKey key: String) throws {
    guard let defaults = scoped() else { throw KeyValueStoreError.notScoped }
    let data = try JSONEncoder().encode(value)
    if let raw = defaults.object(forKey: key), decode(Value.self, from: raw) == nil {
      try moveAside(raw, from: key, in: defaults)
    }
    defaults.set(data, forKey: key)
  }

  private func scoped() -> UserDefaults? {
    guard let defaults else {
      reportIssue("KeyValueStore was used outside an applet's dependency scope.")
      return nil
    }
    return defaults
  }

  private func decode<Value: Decodable>(_ type: Value.Type, from raw: Any) -> Value? {
    guard let data = raw as? Data else { return nil }
    return try? JSONDecoder().decode(type, from: data)
  }

  /// Up to this many short ids are tried when a quarantine key is taken.
  private static let attempts = 16

  /// Copies `raw` to a free quarantine key, then clears `key`. The copy comes
  /// first, so the value is in the suite at every moment. When no key is free,
  /// it throws and leaves `key` as it was.
  private func moveAside(_ raw: Any, from key: String, in defaults: UserDefaults) throws {
    let stamp = now.formatted(Quarantine.timestampStyle)
    var name = StorageNames.quarantine(key, movedAt: stamp)
    for _ in 0..<Self.attempts {
      if defaults.object(forKey: name) == nil {
        defaults.set(raw, forKey: name)
        defaults.removeObject(forKey: key)
        return
      }
      name = StorageNames.quarantine(key, movedAt: "\(stamp)-\(uuid().uuidString.suffix(8).lowercased())")
    }
    throw KeyValueStoreError.noFreeQuarantineKey
  }
}

public enum KeyValueStoreError: Error, Equatable, Sendable {
  /// Nothing set up the store for an applet in this dependency scope.
  case notScoped
  /// Every quarantine key tried for an old value was taken, so the old value
  /// stays where it was.
  case noFreeQuarantineKey
}

extension KeyValueStore: DependencyKey {
  /// The shell sets the real value in each applet's scope.
  public static var liveValue: KeyValueStore { .unscoped }
  public static var testValue: KeyValueStore { .unscoped }
}

extension DependencyValues {
  public var keyValueStore: KeyValueStore {
    get { self[KeyValueStore.self] }
    set { self[KeyValueStore.self] = newValue }
  }
}
