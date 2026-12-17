import AppletKit
import Dependencies
import Foundation
import os

/// `Codable` values in one applet's `UserDefaults` suite.
///
/// Each value is stored as JSON under its key. Use versioned keys, such as
/// `settings.v1`. A stored value that no longer decodes is never lost: it moves
/// to `__quarantine.<key>.<timestamp>` in the same suite, and the caller gets
/// the default.
///
/// Only the shell makes a store for an applet, in the applet's dependency scope.
public struct KeyValueStore: Sendable {
  /// `nil` outside an applet's dependency scope. `UserDefaults` is not marked
  /// `Sendable`, but Apple documents it as thread-safe, so it may cross threads.
  private let suite: UncheckedSendable<UserDefaults>?
  private var defaults: UserDefaults? { suite?.value }
  @Dependency(\.date.now) private var now
  @Dependency(\.uuid) private var uuid
  @Dependency(\.appletLogger) private var logger

  /// Each call reads, checks and writes a key in one step under this lock, so
  /// a reader that moves a bad value aside cannot clear a value that a writer
  /// through `KeyValueStore` has just stored. It is shared by every store,
  /// because two stores can use the same suite. `@Shared(.appStorage)` writes
  /// to the suite without it, but its keys cannot contain a full stop, so they
  /// never meet versioned keys such as `settings.v1`.
  private static let lock = NSLock()

  /// The values in `defaults`.
  ///
  /// Moves aside take their timestamp from `\.date` and, when two meet in one
  /// second, a short id from `\.uuid`, both as they are here.
  init(defaults: UserDefaults) {
    self.suite = UncheckedSendable(defaults)
  }

  private init() {
    self.suite = nil
  }

  /// The values of the applet `id`, in its suite from `suites`.
  static func live(id: AppletID, suites: UserDefaultsSuites) -> KeyValueStore {
    KeyValueStore(defaults: suites.defaults(for: id))
  }

  /// A store that belongs to no applet. Every call reports an issue. Reads
  /// give the default, and writes throw.
  public static var unscoped: KeyValueStore { KeyValueStore() }

  /// The value under `key`, or `defaultValue` when there is none or it does
  /// not decode. A value that does not decode moves aside first.
  public func value<Value: Codable>(forKey key: String, default defaultValue: Value) -> Value {
    guard let defaults = scoped() else { return defaultValue }
    return Self.lock.withLock {
      guard let raw = defaults.object(forKey: key) else { return defaultValue }
      guard let value = decode(Value.self, from: raw) else {
        do {
          try moveAside(raw, from: key, in: defaults)
        } catch {
          // No quarantine key was free. The value stays under `key`, so it is kept either way.
          logger.error(
            "Kept an undecodable value under \(key, privacy: .public) in place: no free quarantine key"
          )
        }
        return defaultValue
      }
      return value
    }
  }

  /// Stores `value` under `key`. An old value that does not decode as `Value`
  /// moves aside first, so a write never replaces data that a reader could not see.
  public func set<Value: Codable>(_ value: Value, forKey key: String) throws {
    guard let defaults = scoped() else { throw KeyValueStoreError.notScoped }
    let data = try JSONEncoder().encode(value)
    try Self.lock.withLock {
      if let raw = defaults.object(forKey: key), decode(Value.self, from: raw) == nil {
        try moveAside(raw, from: key, in: defaults)
      }
      defaults.set(data, forKey: key)
    }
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

  /// Copies `raw` to a free quarantine key, then clears `key`. The copy comes
  /// first, so the value is in the suite at every moment. When no key is free,
  /// it throws and leaves `key` as it was.
  private func moveAside(_ raw: Any, from key: String, in defaults: UserDefaults) throws {
    for stamp in Quarantine.stamps(at: now, uuid: { uuid() }) {
      let name = StorageNames.quarantine(key, movedAt: stamp)
      guard defaults.object(forKey: name) == nil else { continue }
      defaults.set(raw, forKey: name)
      defaults.removeObject(forKey: key)
      return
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
