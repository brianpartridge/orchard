import AppletKit
import CloudKit
import ComposableArchitecture
import SQLiteData
import Testing

@testable import Platform
@testable import QuotesApplet

/// The sync status that Quotes' root reports to the shell, from a fake sync
/// client. The rules are *Status rules* in `docs/plans/0001-icloud-sync.md`.
@MainActor
@Suite struct QuotesSyncStatusTests {
  let database: DatabaseQueue
  /// Each status that the root gave the shell, in order.
  let reported = LockIsolated<[AppletSyncStatus]>([])

  init() throws {
    database = try migratedDatabase()
  }

  func makeStore(
    databaseStatus: QuotesDatabaseStatus = .open,
    sync: QuotesSyncClient
  ) -> TestStoreOf<RootFeature> {
    TestStore(initialState: RootFeature.State(databaseStatus: databaseStatus)) {
      RootFeature()
    } withDependencies: { [database, reported] in
      $0.defaultDatabase = database
      $0.quotesDatabaseStatus = databaseStatus
      $0.quotesSync = sync
      $0.appletContext.setSyncStatus = { status in
        reported.withValue { $0.append(status) }
      }
      // The root's `.task` also tops up the window. The morning quote is
      // off, and there is nothing to cancel, so it does nothing.
      $0.keyValueStore = quotesKeyValueStore()
      $0.notifications = .live(
        for: QuotesApplet.manifest,
        center: InMemoryNotificationCenter().center,
        turn: NotificationTurn()
      )
      $0.timeZoneChanges.changes = { .finished }
    }
  }

  @Test func aSyncOnAppearReportsUpToDate() async {
    let store = makeStore(sync: .runningWithNothingToDo)

    await store.send(.view(.task))
    await store.receive(\.sync.finished) {
      $0.sync.lastSync = .upToDate
      $0.sync.reported = .upToDate
      $0.sync.reportCount = 1
    }
    await store.finish()

    #expect(reported.value == [.upToDate])
  }

  @Test func aNetworkErrorReportsWaitingForICloud() async {
    var sync = QuotesSyncClient.runningWithNothingToDo
    sync.syncChanges = { throw CKError(.networkUnavailable) }
    let store = makeStore(sync: sync)

    await store.send(.view(.task))
    await store.receive(\.sync.finished) {
      $0.sync.lastSync = .waitingForICloud
      $0.sync.reported = .waitingForICloud
      $0.sync.reportCount = 1
    }
    await store.finish()

    #expect(reported.value == [.waitingForICloud])
  }

  @Test func aFullICloudReportsTheProblem() async {
    let (isQuotaExceeded, quota) = AsyncStream<Bool>.makeStream()
    var sync = QuotesSyncClient.runningWithNothingToDo
    sync.isQuotaExceeded = { isQuotaExceeded }
    let store = makeStore(sync: sync)

    await store.send(.view(.task))
    await store.receive(\.sync.finished) {
      $0.sync.lastSync = .upToDate
      $0.sync.reported = .upToDate
      $0.sync.reportCount = 1
    }
    quota.yield(true)
    await store.receive(\.sync.quotaExceededChanged) {
      $0.sync.isQuotaExceeded = true
      $0.sync.reported = .failed(.iCloudFull)
      $0.sync.reportCount = 2
    }
    quota.yield(false)
    await store.receive(\.sync.quotaExceededChanged) {
      $0.sync.isQuotaExceeded = false
      $0.sync.reported = .upToDate
      $0.sync.reportCount = 3
    }
    quota.finish()
    await store.finish()

    #expect(reported.value == [.upToDate, .failed(.iCloudFull), .upToDate])
  }

  @Test func syncingIsReportedWhileTheEngineWorks() async {
    let (isSynchronizing, synchronizing) = AsyncStream<Bool>.makeStream()
    let (sent, send) = AsyncStream<Void>.makeStream()
    var sync = QuotesSyncClient.runningWithNothingToDo
    sync.isSynchronizing = { isSynchronizing }
    sync.syncChanges = {
      for await _ in sent { return }
    }
    let store = makeStore(sync: sync)

    await store.send(.view(.task))
    synchronizing.yield(true)
    await store.receive(\.sync.synchronizingChanged) {
      $0.sync.isSynchronizing = true
      $0.sync.reported = .syncing
      $0.sync.reportCount = 1
    }
    send.yield()
    await store.receive(\.sync.finished) {
      $0.sync.lastSync = .upToDate
    }
    synchronizing.yield(false)
    await store.receive(\.sync.synchronizingChanged) {
      $0.sync.isSynchronizing = false
      $0.sync.reported = .upToDate
      $0.sync.reportCount = 2
    }
    synchronizing.finish()
    await store.finish()

    #expect(reported.value == [.syncing, .upToDate])
  }

  @Test func aReportThatRunsLateIsDropped() {
    let reports = SyncStatusReports()

    // The report of Up to date ran first, though the root chose Syncing first.
    reports.report(.upToDate, number: 2) { status in reported.withValue { $0.append(status) } }
    reports.report(.syncing, number: 1) { status in reported.withValue { $0.append(status) } }

    #expect(reported.value == [.upToDate])
  }

  @Test func aFailedStartReportsCouldNotStart() async {
    var sync = QuotesSyncClient.runningWithNothingToDo
    sync.engineStatus = { .failedToStart }
    let store = makeStore(sync: sync)

    await store.send(.view(.task)) {
      $0.sync.problem = .couldNotStart
      $0.sync.reported = .failed(.couldNotStart)
      $0.sync.reportCount = 1
    }
    await store.finish()

    #expect(reported.value == [.failed(.couldNotStart)])
  }

  @Test func anUnavailableDatabaseReportsIt() async {
    // The client is never asked: with no database, there is no engine.
    let store = makeStore(databaseStatus: .unavailable, sync: QuotesSyncClient())

    await store.send(.view(.task)) {
      $0.sync.problem = .dataUnavailable
      $0.sync.reported = .failed(.dataUnavailable)
      $0.sync.reportCount = 1
    }
    await store.finish()

    #expect(reported.value == [.failed(.dataUnavailable)])
  }

  @Test func aBuildWithoutCloudKitReportsNothing() async {
    let store = makeStore(sync: .off)

    await store.send(.view(.task))
    await store.finish()

    #expect(reported.value == [])
  }

  @Test func aSyncThatEndsWithTheRootReportsNothing() async {
    var sync = QuotesSyncClient.runningWithNothingToDo
    sync.syncChanges = { throw CancellationError() }
    let store = makeStore(sync: sync)

    await store.send(.view(.task))
    await store.finish()

    #expect(reported.value == [])
  }

  @Test(arguments: [
    (CKError.Code.quotaExceeded, AppletSyncStatus.failed(.iCloudFull)),
    (.networkUnavailable, .waitingForICloud),
    (.networkFailure, .waitingForICloud),
    (.notAuthenticated, .waitingForICloud),
    (.serviceUnavailable, .waitingForICloud),
    (.zoneBusy, .waitingForICloud),
    (.requestRateLimited, .waitingForICloud),
    (.serverRejectedRequest, .failed(.couldNotSync)),
    (.permissionFailure, .failed(.couldNotSync)),
  ])
  func eachErrorOfASyncGivesItsStatus(code: CKError.Code, status: AppletSyncStatus) {
    #expect(AppletSyncStatus.afterSync(failingWith: CKError(code)) == status)
  }

  @Test func anErrorFromOutsideCloudKitCouldNotSync() {
    #expect(AppletSyncStatus.afterSync(failingWith: POSIXError(.EIO)) == .failed(.couldNotSync))
  }
}
