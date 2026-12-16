import AppletKit
import Dependencies
import Foundation
import Security

/// Generic passwords in one applet's keychain service.
///
/// Every query names the service `net.brianpartridge.orchard.applet.<id>`, so
/// the client cannot reach another service. Items are readable after the first
/// unlock, on this device only, in the data protection keychain. Nothing here
/// removes an item: a new value moves the old one to
/// `__quarantine.<account>.<timestamp>` in the same service first.
///
/// Only the shell makes a client for an applet, in the applet's dependency scope.
public struct KeychainClient: Sendable {
  private struct Scope: Sendable {
    let service: String
    let backend: KeychainBackend
  }

  /// `nil` outside an applet's dependency scope.
  private let scope: Scope?
  @Dependency(\.date.now) private var now
  @Dependency(\.uuid) private var uuid

  /// Each `set` reads, moves aside and writes in one step under this lock, so
  /// two writes cannot both move the same old value and lose the first new
  /// one. It is shared by every client, because two clients can use the same
  /// service.
  private static let lock = NSLock()

  /// The items of `service`, through `backend`.
  ///
  /// Moves aside take their timestamp from `\.date` and, when two meet in one
  /// second, a short id from `\.uuid`, both as they are here.
  init(service: String, backend: KeychainBackend) {
    self.scope = Scope(service: service, backend: backend)
  }

  private init() {
    self.scope = nil
  }

  /// The items of the applet `id`.
  static func live(id: AppletID, backend: KeychainBackend) -> KeychainClient {
    KeychainClient(service: StorageNames.applet(id), backend: backend)
  }

  /// A client that belongs to no applet. Every call reports an issue and throws.
  public static var unscoped: KeychainClient { KeychainClient() }

  /// The data stored for `account`, or `nil` when there is none.
  public func data(for account: String) throws -> Data? {
    try read(account, in: scoped())
  }

  /// Stores `data` for `account`. An old value that differs moves aside first.
  /// When the move fails, it throws and the old value stays.
  public func set(_ data: Data, for account: String) throws {
    let scope = try scoped()
    try Self.lock.withLock {
      guard let old = try read(account, in: scope) else {
        try add(data, account: account, in: scope)
        return
      }
      guard old != data else { return }
      try moveAside(old, from: account, in: scope)
      let status = scope.backend.update(
        Self.query(service: scope.service, account: account),
        [
          kSecValueData as String: data,
          kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String,
        ]
      )
      guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
    }
  }

  private func read(_ account: String, in scope: Scope) throws -> Data? {
    var query = Self.query(service: scope.service, account: account)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne as String
    let (status, data) = scope.backend.copyData(query)
    switch status {
    case errSecSuccess: return data
    case errSecItemNotFound: return nil
    default: throw KeychainError.unexpectedStatus(status)
    }
  }

  private func moveAside(_ data: Data, from account: String, in scope: Scope) throws {
    for stamp in Quarantine.stamps(at: now, uuid: { uuid() }) {
      do {
        try add(data, account: StorageNames.quarantine(account, movedAt: stamp), in: scope)
        return
      } catch KeychainError.unexpectedStatus(errSecDuplicateItem) {
        continue
      }
    }
    throw KeychainError.noFreeQuarantineAccount
  }

  private func add(_ data: Data, account: String, in scope: Scope) throws {
    var attributes = Self.query(service: scope.service, account: account)
    attributes[kSecValueData as String] = data
    attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
    let status = scope.backend.add(attributes)
    guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
  }

  private func scoped() throws -> Scope {
    guard let scope else {
      reportIssue("KeychainClient was used outside an applet's dependency scope.")
      throw KeychainError.notScoped
    }
    return scope
  }

  /// The attributes that name one item of `service`.
  private static func query(service: String, account: String) -> KeychainAttributes {
    [
      kSecClass as String: kSecClassGenericPassword as String,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecUseDataProtectionKeychain as String: true,
    ]
  }
}

public enum KeychainError: Error, Equatable, Sendable {
  /// The keychain answered with this status.
  case unexpectedStatus(OSStatus)
  /// Every quarantine account tried for the old value was taken, so the old
  /// value stays where it was.
  case noFreeQuarantineAccount
  /// Nothing set up the keychain for an applet in this dependency scope.
  case notScoped
}

extension KeychainClient: DependencyKey {
  /// The shell sets the real value in each applet's scope.
  public static var liveValue: KeychainClient { .unscoped }
  public static var testValue: KeychainClient { .unscoped }
}

extension DependencyValues {
  public var keychain: KeychainClient {
    get { self[KeychainClient.self] }
    set { self[KeychainClient.self] = newValue }
  }
}
