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
public struct KeychainClient: Sendable {
  /// `nil` outside an applet's dependency scope.
  private let service: String?
  private let backend: KeychainBackend
  @Dependency(\.date.now) private var now
  @Dependency(\.uuid) private var uuid

  /// The items of `service`, through `backend`.
  ///
  /// Moves aside take their timestamp from `\.date` and, when two meet in one
  /// second, a short id from `\.uuid`, both as they are here.
  public init(service: String, backend: KeychainBackend) {
    self.service = service
    self.backend = backend
  }

  private init() {
    self.service = nil
    self.backend = KeychainBackend(
      add: { _ in errSecNotAvailable },
      copyData: { _ in (errSecNotAvailable, nil) },
      update: { _, _ in errSecNotAvailable }
    )
  }

  /// The items of the applet `id`.
  public static func live(id: AppletID, backend: KeychainBackend) -> KeychainClient {
    KeychainClient(service: StorageNames.applet(id), backend: backend)
  }

  /// A client that belongs to no applet. Every call reports an issue and throws.
  public static var unscoped: KeychainClient { KeychainClient() }

  /// The data stored for `account`, or `nil` when there is none.
  public func data(for account: String) throws -> Data? {
    let service = try scoped()
    var query = Self.query(service: service, account: account)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne as String
    let (status, data) = backend.copyData(query)
    switch status {
    case errSecSuccess: return data
    case errSecItemNotFound: return nil
    default: throw KeychainError.unexpectedStatus(status)
    }
  }

  /// Stores `data` for `account`. An old value that differs moves aside first.
  /// When the move fails, it throws and the old value stays.
  public func set(_ data: Data, for account: String) throws {
    let service = try scoped()
    guard let old = try self.data(for: account) else {
      try add(data, service: service, account: account)
      return
    }
    guard old != data else { return }
    try moveAside(old, from: account, service: service)
    let status = backend.update(
      Self.query(service: service, account: account),
      [
        kSecValueData as String: data,
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String,
      ]
    )
    guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
  }

  /// Up to this many short ids are tried when a quarantine account is taken.
  private static let attempts = 16

  private func moveAside(_ data: Data, from account: String, service: String) throws {
    let stamp = now.formatted(Quarantine.timestampStyle)
    var name = StorageNames.quarantine(account, movedAt: stamp)
    for _ in 0..<Self.attempts {
      do {
        try add(data, service: service, account: name)
        return
      } catch KeychainError.unexpectedStatus(errSecDuplicateItem) {
        name = StorageNames.quarantine(
          account,
          movedAt: "\(stamp)-\(uuid().uuidString.suffix(8).lowercased())"
        )
      }
    }
    throw KeychainError.noFreeQuarantineAccount
  }

  private func add(_ data: Data, service: String, account: String) throws {
    var attributes = Self.query(service: service, account: account)
    attributes[kSecValueData as String] = data
    attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
    let status = backend.add(attributes)
    guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
  }

  private func scoped() throws -> String {
    guard let service else {
      reportIssue("KeychainClient was used outside an applet's dependency scope.")
      throw KeychainError.notScoped
    }
    return service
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
