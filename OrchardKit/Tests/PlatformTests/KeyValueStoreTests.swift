import Dependencies
import Foundation
import Testing

@_spi(AppletHost) @testable import Platform

@Suite struct KeyValueStoreTests {
  let suites = UserDefaultsSuites.testValue

  struct Settings: Codable, Equatable {
    var hour: Int
    var isEnabled: Bool
  }

  func store(for id: String) -> KeyValueStore {
    withDependencies {
      $0.date.now = movedAt
      $0.uuid = .incrementing
    } operation: {
      KeyValueStore.live(id: appletID(id), suites: suites)
    }
  }

  @Test func roundTripsACodableValue() throws {
    let store = store(for: "quotes")

    try store.set(Settings(hour: 8, isEnabled: true), forKey: "settings.v1")

    #expect(
      store.value(forKey: "settings.v1", default: Settings(hour: 9, isEnabled: false))
        == Settings(hour: 8, isEnabled: true)
    )
  }

  @Test func givesTheDefaultForAMissingKey() {
    #expect(store(for: "quotes").value(forKey: "settings.v1", default: 9) == 9)
  }

  @Test func keepsAppletsApart() throws {
    try store(for: "counter").set(1, forKey: "settings.v1")
    try store(for: "quotes").set(2, forKey: "settings.v1")

    #expect(store(for: "counter").value(forKey: "settings.v1", default: 0) == 1)
    #expect(store(for: "quotes").value(forKey: "settings.v1", default: 0) == 2)
    #expect(store(for: "counter-quotes").value(forKey: "settings.v1", default: 0) == 0)
  }

  @Test func namesTheSuiteAfterTheApplet() {
    let names = LockIsolated<[String]>([])
    let suites = UserDefaultsSuites { name in
      names.withValue { $0.append(name) }
      return UserDefaultsSuites.testValue.defaults(for: appletID("counter"))
    }

    _ = KeyValueStore.live(id: appletID("counter"), suites: suites)

    #expect(names.value == ["net.brianpartridge.orchard.applet.counter"])
  }

  @Test func theShellHasItsOwnSuite() throws {
    let names = LockIsolated<[String]>([])
    let suites = suites
    let shell = withDependencies {
      $0.userDefaultsSuites = UserDefaultsSuites { name in
        names.withValue { $0.append(name) }
        return suites.defaults(named: name)
      }
      $0.scopeToShell()
    } operation: {
      @Dependency(\.keyValueStore) var store
      return store
    }

    try shell.set(1, forKey: "launcher.v1")

    #expect(names.value == ["net.brianpartridge.orchard.shell"])
    #expect(shell.value(forKey: "launcher.v1", default: 0) == 1)
    #expect(store(for: "shell").value(forKey: "launcher.v1", default: 0) == 0)
  }

  @Test func keepsTheRawValueWhenDecodingFails() {
    let defaults = suites.defaults(for: appletID("counter"))
    defaults.set("eight", forKey: "settings.v1")

    let value = store(for: "counter").value(
      forKey: "settings.v1",
      default: Settings(hour: 9, isEnabled: false)
    )

    #expect(value == Settings(hour: 9, isEnabled: false))
    #expect(defaults.string(forKey: "__quarantine.settings.v1.20261212T081000Z") == "eight")
    #expect(defaults.object(forKey: "settings.v1") == nil)
  }

  @Test func twoFailuresInOneSecondKeepBothValues() throws {
    let defaults = suites.defaults(for: appletID("counter"))
    let store = store(for: "counter")
    defaults.set(Data("{".utf8), forKey: "settings.v1")
    _ = store.value(forKey: "settings.v1", default: 0)
    defaults.set(Data("[".utf8), forKey: "settings.v1")

    _ = store.value(forKey: "settings.v1", default: 0)

    #expect(defaults.data(forKey: "__quarantine.settings.v1.20261212T081000Z") == Data("{".utf8))
    #expect(defaults.data(forKey: "__quarantine.settings.v1.20261212T081000Z-00000000") == Data("[".utf8))
  }

  @Test func writingOverAnUndecodableValueKeepsIt() throws {
    let defaults = suites.defaults(for: appletID("counter"))
    defaults.set("eight", forKey: "settings.v1")

    try store(for: "counter").set(Settings(hour: 8, isEnabled: true), forKey: "settings.v1")

    #expect(defaults.string(forKey: "__quarantine.settings.v1.20261212T081000Z") == "eight")
    #expect(
      store(for: "counter").value(forKey: "settings.v1", default: Settings(hour: 9, isEnabled: false))
        == Settings(hour: 8, isEnabled: true)
    )
  }

  @Test func replacingADecodableValueKeepsNoCopy() throws {
    let store = store(for: "counter")
    try store.set(1, forKey: "settings.v1")

    try store.set(2, forKey: "settings.v1")

    let keys = suites.defaults(for: appletID("counter")).dictionaryRepresentation().keys
    #expect(!keys.contains { $0.hasPrefix("__quarantine.") })
    #expect(store.value(forKey: "settings.v1", default: 0) == 2)
  }

  @Test func aReadAndAWriteAtOnceKeepBothValues() async throws {
    let defaults = suites.defaults(for: appletID("counter"))
    let store = store(for: "counter")
    let rounds = 1...100
    for round in rounds {
      defaults.set("eight", forKey: "round\(round).v1")
    }

    // Each round races one read and one write on a key that holds a bad value.
    try await withThrowingTaskGroup(of: Void.self) { group in
      for round in rounds {
        group.addTask { _ = store.value(forKey: "round\(round).v1", default: 0) }
        group.addTask { try store.set(round, forKey: "round\(round).v1") }
      }
      try await group.waitForAll()
    }

    let moved = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("__quarantine.") }
    #expect(moved.count == rounds.count)
    #expect(rounds.allSatisfy { store.value(forKey: "round\($0).v1", default: 0) == $0 })
  }

  @Test func aFullQuarantineKeepsTheValueInPlace() {
    let defaults = suites.defaults(for: appletID("counter"))
    defaults.set("eight", forKey: "settings.v1")
    for stamp in everyStampAtMovedAt {
      defaults.set("older", forKey: "__quarantine.settings.v1.\(stamp)")
    }

    #expect(store(for: "counter").value(forKey: "settings.v1", default: 9) == 9)
    #expect(defaults.string(forKey: "settings.v1") == "eight")
    #expect(throws: KeyValueStoreError.noFreeQuarantineKey) {
      try store(for: "counter").set(1, forKey: "settings.v1")
    }
    #expect(defaults.string(forKey: "settings.v1") == "eight")
  }

  @Test func outsideAnAppletEveryCallFails() {
    @Dependency(\.keyValueStore) var store

    withKnownIssue {
      #expect(store.value(forKey: "settings.v1", default: 9) == 9)
      #expect(throws: KeyValueStoreError.notScoped) { try store.set(1, forKey: "settings.v1") }
    }
  }
}
