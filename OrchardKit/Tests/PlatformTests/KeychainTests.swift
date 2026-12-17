import Dependencies
import Foundation
import Security
import Testing

@testable import Platform

@Suite struct KeychainTests {
  let service = "net.brianpartridge.orchard.applet.counter"

  func client(_ keychain: InMemoryKeychain, for id: String = "counter") -> KeychainClient {
    withDependencies {
      $0.date.now = movedAt
      $0.uuid = .incrementing
    } operation: {
      KeychainClient.live(id: appletID(id), backend: keychain.backend)
    }
  }

  @Test func onlyUsesItsOwnService() throws {
    let other = InMemoryKeychain.Item(
      service: "net.brianpartridge.orchard.applet.quotes",
      account: "token",
      data: Data("quotes".utf8)
    )
    let keychain = InMemoryKeychain(items: [other])
    let client = client(keychain)

    #expect(try client.data(for: "token") == nil)
    try client.set(Data("one".utf8), for: "token")
    try client.set(Data("two".utf8), for: "token")

    #expect(try client.data(for: "token") == Data("two".utf8))
    #expect(keychain.items.first?.data == Data("quotes".utf8))
    #expect(
      keychain.calls.allSatisfy { $0.query[kSecAttrService as String] as? String == service }
    )
    #expect(
      keychain.calls.allSatisfy {
        $0.query[kSecClass as String] as? String == kSecClassGenericPassword as String
      }
    )
  }

  @Test func replacingMovesTheOldValueAside() throws {
    let keychain = InMemoryKeychain()
    let client = client(keychain)
    try client.set(Data("one".utf8), for: "token")

    try client.set(Data("two".utf8), for: "token")

    #expect(try client.data(for: "token") == Data("two".utf8))
    #expect(try client.data(for: "__quarantine.token.20261212T081000Z") == Data("one".utf8))
    #expect(keychain.items.map(\.account) == ["token", "__quarantine.token.20261212T081000Z"])
  }

  @Test func theOldValueMovesBeforeTheNewOneIsWritten() throws {
    let keychain = InMemoryKeychain(
      items: [InMemoryKeychain.Item(service: service, account: "token", data: Data("one".utf8))]
    )

    try client(keychain).set(Data("two".utf8), for: "token")

    let writes = keychain.calls.compactMap { call -> String? in
      switch call {
      case .add(let attributes): "add \(attributes[kSecAttrAccount as String] as? String ?? "")"
      case .update(let query, _): "update \(query[kSecAttrAccount as String] as? String ?? "")"
      case .copyData: nil
      }
    }
    #expect(writes == ["add __quarantine.token.20261212T081000Z", "update token"])
  }

  @Test func twoReplacementsInOneSecondKeepBothOldValues() throws {
    let keychain = InMemoryKeychain()
    let client = client(keychain)
    try client.set(Data("one".utf8), for: "token")
    try client.set(Data("two".utf8), for: "token")

    try client.set(Data("three".utf8), for: "token")

    #expect(try client.data(for: "__quarantine.token.20261212T081000Z") == Data("one".utf8))
    #expect(try client.data(for: "__quarantine.token.20261212T081000Z-00000000") == Data("two".utf8))
    #expect(try client.data(for: "token") == Data("three".utf8))
  }

  @Test func writingTheSameValueMovesNothing() throws {
    let keychain = InMemoryKeychain()
    let client = client(keychain)
    try client.set(Data("one".utf8), for: "token")

    try client.set(Data("one".utf8), for: "token")

    #expect(keychain.items.map(\.account) == ["token"])
  }

  @Test func aFailedMoveKeepsTheOldValue() throws {
    let keychain = InMemoryKeychain(
      items: [InMemoryKeychain.Item(service: service, account: "token", data: Data("one".utf8))]
    )
    let inner = keychain.backend
    let backend = KeychainBackend(
      add: { _ in errSecInteractionNotAllowed },
      copyData: inner.copyData,
      update: inner.update
    )
    let client = withDependencies {
      $0.date.now = movedAt
    } operation: {
      KeychainClient.live(id: appletID("counter"), backend: backend)
    }

    #expect(throws: KeychainError.unexpectedStatus(errSecInteractionNotAllowed)) {
      try client.set(Data("two".utf8), for: "token")
    }
    #expect(try client.data(for: "token") == Data("one".utf8))
  }

  @Test func aFullQuarantineKeepsTheOldValue() throws {
    let keychain = InMemoryKeychain(
      items: [InMemoryKeychain.Item(service: service, account: "token", data: Data("one".utf8))]
        + everyStampAtMovedAt.map {
          InMemoryKeychain.Item(
            service: service,
            account: "__quarantine.token.\($0)",
            data: Data("older".utf8)
          )
        }
    )

    #expect(throws: KeychainError.noFreeQuarantineAccount) {
      try client(keychain).set(Data("two".utf8), for: "token")
    }
    #expect(try client(keychain).data(for: "token") == Data("one".utf8))
  }

  @Test func writesAtOnceKeepEveryOldValue() async throws {
    let keychain = InMemoryKeychain()
    let client = client(keychain)

    try await withThrowingTaskGroup(of: Void.self) { group in
      for value in 1...50 {
        group.addTask { try client.set(Data("\(value)".utf8), for: "token") }
      }
      try await group.waitForAll()
    }

    #expect(keychain.items.count == 50)
    #expect(Set(keychain.items.compactMap(\.data)).count == 50)
  }

  @Test func usesThisDeviceOnlyAccess() throws {
    let keychain = InMemoryKeychain()
    let client = client(keychain)

    try client.set(Data("one".utf8), for: "token")
    try client.set(Data("two".utf8), for: "token")

    #expect(keychain.items.count == 2)
    #expect(
      keychain.items.allSatisfy {
        $0.attributes[kSecAttrAccessible as String] as? String
          == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
      }
    )
    #expect(
      keychain.calls.allSatisfy { $0.query[kSecUseDataProtectionKeychain as String] as? Bool == true }
    )
  }

  @Test func outsideAnAppletEveryCallFails() {
    @Dependency(\.keychain) var keychain

    withKnownIssue {
      #expect(throws: KeychainError.notScoped) { try keychain.data(for: "token") }
      #expect(throws: KeychainError.notScoped) { try keychain.set(Data("one".utf8), for: "token") }
    }
  }
}
