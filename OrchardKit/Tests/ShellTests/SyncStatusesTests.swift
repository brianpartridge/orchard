import AppletKit
import Dependencies
import Foundation
@_spi(AppletHost) import Platform
import Testing
import os

@testable import Shell

@Suite struct SyncStatusesTests {
  /// The shell's suite, in a new temporary directory. Two `SyncStatuses` on
  /// it are two launches of the app.
  let store = withDependencies {
    $0.scopeToShell()
  } operation: {
    @Dependency(\.keyValueStore) var store
    return store
  }

  func makeStatuses() -> SyncStatuses {
    SyncStatuses(store: store, logger: Logger(subsystem: "OrchardTests", category: "sync"))
  }

  /// The statuses that a new listener gets first.
  func statuses(of syncStatuses: SyncStatuses) async -> [String: AppletSyncStatus]? {
    var listener = syncStatuses.changes().makeAsyncIterator()
    return await listener.next()
  }

  @Test func savesASettledStatus() async {
    let statuses = makeStatuses()

    statuses.set(.upToDate, for: "counter")
    statuses.set(.failed(.iCloudFull), for: "quotes")

    let relaunched = makeStatuses()
    #expect(await self.statuses(of: relaunched) == ["counter": .upToDate, "quotes": .failed(.iCloudFull)])
  }

  @Test func keepsSyncingInMemoryOnly() async {
    let statuses = makeStatuses()
    statuses.set(.waitingForICloud, for: "counter")

    statuses.set(.syncing, for: "counter")

    #expect(await self.statuses(of: statuses) == ["counter": .syncing])
    #expect(await self.statuses(of: makeStatuses()) == ["counter": .waitingForICloud])
    #expect(
      store.value(forKey: SyncStatuses.key, default: [String: String]()) == ["counter": "waitingForICloud"]
    )
  }

  @Test func aSettledStatusEndsSyncing() async {
    let statuses = makeStatuses()
    statuses.set(.syncing, for: "counter")

    statuses.set(.upToDate, for: "counter")

    #expect(await self.statuses(of: statuses) == ["counter": .upToDate])
  }

  @Test func readsAStatusFromANewerBuild() async throws {
    try store.set(
      ["counter": "pausedForBattery", "quotes": "failed.tooManyDevices"],
      forKey: SyncStatuses.key
    )
    let statuses = makeStatuses()

    let read = try #require(await self.statuses(of: statuses))
    statuses.set(.upToDate, for: "almanac")

    #expect(read["counter"] == .unknown("pausedForBattery"))
    #expect(read["counter"]?.resolved == .waitingForICloud)
    #expect(read["quotes"] == .unknown("failed.tooManyDevices"))
    #expect(
      store.value(forKey: SyncStatuses.key, default: [String: String]()) == [
        "counter": "pausedForBattery",
        "quotes": "failed.tooManyDevices",
        "almanac": "upToDate",
      ]
    )
  }

  @Test func keepsTheStatusOfAnAppletNotInThisBuild() async {
    makeStatuses().set(.failed(.couldNotSync), for: "retired")
    let relaunched = makeStatuses()

    relaunched.set(.upToDate, for: "counter")

    #expect(
      await statuses(of: makeStatuses()) == ["retired": .failed(.couldNotSync), "counter": .upToDate]
    )
  }

  @Test func listenersGetEachChange() async {
    let statuses = makeStatuses()
    var first = statuses.changes().makeAsyncIterator()
    var second = statuses.changes().makeAsyncIterator()
    #expect(await first.next() == [:])
    #expect(await second.next() == [:])

    statuses.set(.syncing, for: "counter")
    #expect(await first.next() == ["counter": .syncing])
    #expect(await second.next() == ["counter": .syncing])

    statuses.set(.upToDate, for: "counter")
    #expect(await first.next() == ["counter": .upToDate])
    #expect(await second.next() == ["counter": .upToDate])
  }

  @Test func aStatusThatIsNotSavedIsNotShown() async throws {
    // The unscoped store reports an issue on every call and throws on every write.
    let statuses = SyncStatuses(store: .unscoped, logger: Logger(subsystem: "OrchardTests", category: "sync"))
    var listener: AsyncStream<[String: AppletSyncStatus]>.Iterator?
    var shown: [String: AppletSyncStatus]?
    await withKnownIssue {
      listener = statuses.changes().makeAsyncIterator()
      _ = await listener?.next()
      statuses.set(.upToDate, for: "counter")
      shown = await listener?.next()
    }

    #expect(shown == [:])
  }
}
