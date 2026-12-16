import Dependencies
import Foundation
import Security

/// A keychain query or set of attributes, with the `kSec…` constants as keys.
public typealias KeychainAttributes = [String: any Sendable]

/// The `SecItem*` calls that ``KeychainClient`` makes, behind closures.
///
/// There is no call that removes an item. Host tests use ``InMemoryKeychain``,
/// so they never reach the real keychain.
public struct KeychainBackend: Sendable {
  /// `SecItemAdd`, with no result.
  public var add: @Sendable (_ attributes: KeychainAttributes) -> OSStatus
  /// `SecItemCopyMatching` for a query that asks for the data of one item.
  public var copyData: @Sendable (_ query: KeychainAttributes) -> (status: OSStatus, data: Data?)
  /// `SecItemUpdate`.
  public var update: @Sendable (_ query: KeychainAttributes, _ attributes: KeychainAttributes) -> OSStatus

  public init(
    add: @escaping @Sendable (_ attributes: KeychainAttributes) -> OSStatus,
    copyData: @escaping @Sendable (_ query: KeychainAttributes) -> (status: OSStatus, data: Data?),
    update: @escaping @Sendable (_ query: KeychainAttributes, _ attributes: KeychainAttributes) -> OSStatus
  ) {
    self.add = add
    self.copyData = copyData
    self.update = update
  }

  /// The keychain of this device.
  public static var system: KeychainBackend {
    KeychainBackend(
      add: { attributes in
        SecItemAdd(attributes as [String: Any] as CFDictionary, nil)
      },
      copyData: { query in
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as [String: Any] as CFDictionary, &result)
        return (status, result as? Data)
      },
      update: { query, attributes in
        SecItemUpdate(query as [String: Any] as CFDictionary, attributes as [String: Any] as CFDictionary)
      }
    )
  }
}

extension KeychainBackend: DependencyKey {
  public static var liveValue: KeychainBackend { .system }
  /// A new in-memory keychain for each test.
  public static var testValue: KeychainBackend { InMemoryKeychain().backend }
}

extension DependencyValues {
  public var keychainBackend: KeychainBackend {
    get { self[KeychainBackend.self] }
    set { self[KeychainBackend.self] = newValue }
  }
}

/// A keychain of generic passwords in memory, for tests.
///
/// It understands the queries that ``KeychainClient`` makes: items are found
/// by class, service and account. It records every call.
public final class InMemoryKeychain: Sendable {
  /// One stored item, with every attribute it was added with.
  public struct Item: Sendable {
    public var attributes: KeychainAttributes

    public var service: String? { attributes[kSecAttrService as String] as? String }
    public var account: String? { attributes[kSecAttrAccount as String] as? String }
    public var data: Data? { attributes[kSecValueData as String] as? Data }
  }

  public enum Call: Sendable {
    case add(KeychainAttributes)
    case copyData(KeychainAttributes)
    case update(query: KeychainAttributes, attributes: KeychainAttributes)

    /// The query or attributes that name the item.
    public var query: KeychainAttributes {
      switch self {
      case .add(let attributes): attributes
      case .copyData(let query): query
      case .update(let query, _): query
      }
    }
  }

  private let state = LockIsolated<(items: [Item], calls: [Call])>(([], []))

  public init(items: [Item] = []) {
    state.withValue { $0.items = items }
  }

  /// The items, in the order they were added.
  public var items: [Item] { state.value.items }
  /// Every call, in order.
  public var calls: [Call] { state.value.calls }

  public var backend: KeychainBackend {
    KeychainBackend(
      add: { attributes in
        self.state.withValue { state in
          state.calls.append(.add(attributes))
          guard Self.index(matching: attributes, in: state.items) == nil else { return errSecDuplicateItem }
          state.items.append(Item(attributes: attributes))
          return errSecSuccess
        }
      },
      copyData: { query in
        self.state.withValue { state in
          state.calls.append(.copyData(query))
          guard let index = Self.index(matching: query, in: state.items) else {
            return (errSecItemNotFound, nil)
          }
          return (errSecSuccess, state.items[index].data)
        }
      },
      update: { query, attributes in
        self.state.withValue { state in
          state.calls.append(.update(query: query, attributes: attributes))
          guard let index = Self.index(matching: query, in: state.items) else { return errSecItemNotFound }
          state.items[index].attributes.merge(attributes) { _, new in new }
          return errSecSuccess
        }
      }
    )
  }

  private static func index(matching query: KeychainAttributes, in items: [Item]) -> Int? {
    let keys = [kSecClass, kSecAttrService, kSecAttrAccount].map { $0 as String }
    return items.firstIndex { item in
      keys.allSatisfy { key in
        item.attributes[key] as? String == query[key] as? String
      }
    }
  }
}

extension InMemoryKeychain.Item {
  /// A generic password, as another app or applet might have added it.
  public init(service: String, account: String, data: Data) {
    self.attributes = [
      kSecClass as String: kSecClassGenericPassword as String,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecValueData as String: data,
    ]
  }
}
