import AppletKit
import CloudKit
import ComposableArchitecture
import SQLiteData
import Testing

@testable import CounterApplet

/// The sync status that Counter's root reports to the shell, from a fake
/// sync client. The rules are *Status rules* in `docs/plans/0001-icloud-sync.md`.
@MainActor
@Suite struct CounterSyncStatusTests {
  let database: DatabaseQueue
  /// Each status that the root gave the shell, in order.
  let reported = LockIsolated<[AppletSyncStatus]>([])

  init() throws {
    database = try migratedDatabase()
  }

  /// A client whose engine runs, and whose streams have ended, so that only
  /// what a test sets happens.
  func runningClient() -> CounterSyncClient {
    CounterSyncClient(
      engineStatus: { .running },
      isSynchronizing: { .finished },
      isQuotaExceeded: { .finished },
      syncChanges: {},
      accountQuestions: { .finished },
      stop: {}
    )
  }

  func makeStore(
    databaseStatus: CounterDatabaseStatus = .open,
    sync: CounterSyncClient
  ) -> TestStoreOf<RootFeature> {
    withDependencies {
      $0.defaultDatabase = database
    } operation: {
      TestStore(initialState: RootFeature.State(databaseStatus: databaseStatus)) {
        RootFeature()
      } withDependencies: { [database, reported] in
        $0.defaultDatabase = database
        $0.counterSync = sync
        $0.appletContext.setSyncStatus = { status in
          reported.withValue { $0.append(status) }
        }
      }
    }
  }

  @Test func aSyncOnAppearReportsUpToDate() async {
    let store = makeStore(sync: runningClient())

    await store.send(.view(.task))
    await store.receive(\.sync.finished) {
      $0.sync.lastSync = .upToDate
      $0.sync.reported = .upToDate
    }

    #expect(reported.value == [.upToDate])
  }

  @Test func aNetworkErrorReportsWaitingForICloud() async {
    var sync = runningClient()
    sync.syncChanges = { throw CKError(.networkUnavailable) }
    let store = makeStore(sync: sync)

    await store.send(.view(.task))
    await store.receive(\.sync.finished) {
      $0.sync.lastSync = .waitingForICloud
      $0.sync.reported = .waitingForICloud
    }

    #expect(reported.value == [.waitingForICloud])
  }

  @Test func aFullICloudReportsTheProblem() async {
    let (isQuotaExceeded, quota) = AsyncStream<Bool>.makeStream()
    var sync = runningClient()
    sync.isQuotaExceeded = { isQuotaExceeded }
    let store = makeStore(sync: sync)

    await store.send(.view(.task))
    await store.receive(\.sync.finished) {
      $0.sync.lastSync = .upToDate
      $0.sync.reported = .upToDate
    }
    quota.yield(true)
    await store.receive(\.sync.quotaExceededChanged) {
      $0.sync.isQuotaExceeded = true
      $0.sync.reported = .failed(.iCloudFull)
    }
    quota.yield(false)
    await store.receive(\.sync.quotaExceededChanged) {
      $0.sync.isQuotaExceeded = false
      $0.sync.reported = .upToDate
    }
    quota.finish()
    await store.finish()

    #expect(reported.value == [.upToDate, .failed(.iCloudFull), .upToDate])
  }

  @Test func syncingIsReportedWhileTheEngineWorks() async {
    let (isSynchronizing, synchronizing) = AsyncStream<Bool>.makeStream()
    let (sent, send) = AsyncStream<Void>.makeStream()
    var sync = runningClient()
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
    }
    send.yield()
    await store.receive(\.sync.finished) {
      $0.sync.lastSync = .upToDate
    }
    synchronizing.yield(false)
    await store.receive(\.sync.synchronizingChanged) {
      $0.sync.isSynchronizing = false
      $0.sync.reported = .upToDate
    }
    synchronizing.finish()
    await store.finish()

    #expect(reported.value == [.syncing, .upToDate])
  }

  @Test func aFailedStartReportsCouldNotStart() async {
    var sync = runningClient()
    sync.engineStatus = { .failedToStart }
    let store = makeStore(sync: sync)

    await store.send(.view(.task)) {
      $0.sync.problem = .couldNotStart
      $0.sync.reported = .failed(.couldNotStart)
    }
    await store.finish()

    #expect(reported.value == [.failed(.couldNotStart)])
  }

  @Test func anUnavailableDatabaseReportsIt() async {
    // The client is never asked: with no database, there is no engine.
    let store = makeStore(databaseStatus: .unavailable, sync: CounterSyncClient())

    await store.send(.view(.task)) {
      $0.sync.problem = .dataUnavailable
      $0.sync.reported = .failed(.dataUnavailable)
    }
    await store.finish()

    #expect(reported.value == [.failed(.dataUnavailable)])
  }

  @Test func aBuildWithoutCloudKitReportsNothing() async {
    var sync = runningClient()
    sync.engineStatus = { .off }
    let store = makeStore(sync: sync)

    await store.send(.view(.task))
    await store.finish()

    #expect(reported.value == [])
  }

  @Test func aSyncThatEndsWithTheListReportsNothing() async {
    var sync = runningClient()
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
