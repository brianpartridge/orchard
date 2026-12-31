import AppletKit
import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import CounterApplet

/// The question that Counter's root asks after a change of the iCloud
/// account, from a fake sync client that keeps the question in memory.
@MainActor
@Suite struct AccountQuestionTests {
  let database: DatabaseQueue
  /// The question that the fake client keeps, as Counter's suite would.
  let saved = LockIsolated<CounterAccountQuestion?>(nil)
  /// Each call to the fake client that changes something, in order.
  let calls = LockIsolated<[String]>([])

  init() throws {
    database = try migratedDatabase()
    try database.write { db in
      try Counter.insert {
        Counter(
          id: UUID(1),
          title: "Coffee",
          count: 3,
          position: 1,
          createdAt: Date(timeIntervalSince1970: 0),
          updatedAt: Date(timeIntervalSince1970: 0)
        )
      }
      .execute(db)
    }
  }

  /// A client with an engine, which keeps the question in ``saved`` and logs
  /// each call in ``calls``. Its explicit sync ends with the list, so it
  /// reports no status.
  ///
  /// - Parameters:
  ///   - questions: The questions that come while Counter is open.
  ///   - removal: What the removal does after it is logged.
  func client(
    questions: AsyncStream<CounterAccountQuestion> = .finished,
    removal: @escaping @Sendable () throws -> Void = {}
  ) -> CounterSyncClient {
    var client = CounterSyncClient.runningWithNothingToDo
    client.syncChanges = { throw CancellationError() }
    client.accountQuestions = { questions }
    client.openQuestion = { [saved] in saved.value }
    client.closeQuestion = { [saved, calls] in
      calls.withValue { $0.append("closeQuestion") }
      saved.setValue(nil)
    }
    client.removeLocalData = { [calls] in
      calls.withValue { $0.append("removeLocalData") }
      try removal()
    }
    return client
  }

  /// Each status that the root gave the shell, in order.
  let reported = LockIsolated<[AppletSyncStatus]>([])

  func makeStore(
    alert: AlertState<RootFeature.Action.Alert>? = nil,
    isRemoving: Bool = false,
    sync: CounterSyncClient
  ) -> TestStoreOf<RootFeature> {
    withDependencies {
      $0.defaultDatabase = database
    } operation: {
      var state = RootFeature.State(databaseStatus: .open)
      state.alert = alert
      state.isRemoving = isRemoving
      return TestStore(initialState: state) {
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

  func counters() throws -> [Counter] {
    try database.read { try Counter.all.fetchAll($0) }
  }

  @Test func anOpenQuestionShowsOnAppear() async {
    saved.setValue(CounterAccountQuestion(change: .signOut))
    let store = makeStore(sync: client())

    await store.send(.view(.task))
    await store.receive(\.sync.accountQuestionOpened) {
      $0.alert = .accountQuestion(CounterAccountQuestion(change: .signOut))
    }
    await store.finish()

    #expect(calls.value == [])
  }

  @Test func aChangeOfAccountHasItsOwnTitle() {
    let signOut = AlertState<RootFeature.Action.Alert>.accountQuestion(
      CounterAccountQuestion(change: .signOut)
    )
    let switchAccounts = AlertState<RootFeature.Action.Alert>.accountQuestion(
      CounterAccountQuestion(change: .switchAccounts)
    )

    #expect(String(state: signOut.title) == "You signed out of iCloud")
    #expect(String(state: switchAccounts.title) == "The iCloud account changed")
  }

  @Test func keepIsTheDefault() throws {
    let alert = AlertState<RootFeature.Action.Alert>.accountQuestion(CounterAccountQuestion(change: .signOut))

    let keep = try #require(alert.buttons.first)
    #expect(keep.role == .cancel)
    #expect(String(state: keep.label) == "Keep on This Device")
    let remove = try #require(alert.buttons.last)
    #expect(remove.role == .destructive)
    #expect(String(state: remove.label) == "Remove from This Device…")
    #expect(alert.buttons.count == 2)
  }

  @Test func keepClosesTheQuestionAndChangesNothing() async throws {
    let question = CounterAccountQuestion(change: .signOut)
    saved.setValue(question)
    let before = try counters()
    let store = makeStore(alert: .accountQuestion(question), sync: client())

    await store.send(.alert(.presented(.keepTapped))) {
      $0.alert = nil
    }
    await store.finish()

    #expect(saved.value == nil)
    #expect(calls.value == ["closeQuestion"])
    #expect(try counters() == before)
  }

  @Test func removeAsksAgain() async {
    let question = CounterAccountQuestion(change: .switchAccounts)
    saved.setValue(question)
    let store = makeStore(alert: .accountQuestion(question), sync: client())

    await store.send(.alert(.presented(.removeTapped))) {
      $0.alert = .confirmRemoval
    }
    await store.finish()

    #expect(saved.value == question)
    #expect(calls.value == [])
  }

  @Test func cancelInTheSecondAlertKeeps() async throws {
    saved.setValue(CounterAccountQuestion(change: .signOut))
    let before = try counters()
    let store = makeStore(alert: .confirmRemoval, sync: client())

    await store.send(.alert(.presented(.keepTapped))) {
      $0.alert = nil
    }
    await store.finish()

    #expect(saved.value == nil)
    #expect(calls.value == ["closeQuestion"])
    #expect(try counters() == before)
  }

  @Test func removeBacksUpThenRemoves() async {
    saved.setValue(CounterAccountQuestion(change: .signOut))
    let store = makeStore(alert: .confirmRemoval, sync: client())

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    await store.receive(\.sync.removalEnded, .removed) {
      $0.isRemoving = false
    }
    await store.finish()

    // The removal writes the backup first, as `removalWritesTheSecondBackupFirst()` shows.
    #expect(calls.value == ["removeLocalData", "closeQuestion"])
    #expect(saved.value == nil)
  }

  @Test func afterARemovalTheEngineIsWatchedAgain() async {
    let (isSynchronizing, synchronizing) = AsyncStream<Bool>.makeStream()
    var sync = client()
    sync.isSynchronizing = { isSynchronizing }
    let store = makeStore(alert: .confirmRemoval, sync: sync)

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    await store.receive(\.sync.removalEnded, .removed) {
      $0.isRemoving = false
    }
    synchronizing.yield(true)
    await store.receive(\.sync.synchronizingChanged) {
      $0.sync.isSynchronizing = true
      $0.sync.reported = .syncing
      $0.sync.reportCount = 1
    }
    synchronizing.finish()
    await store.finish()

    #expect(reported.value == [.syncing])
  }

  @Test func afterAFailedRemovalTheEngineIsWatchedAgain() async {
    let (isSynchronizing, synchronizing) = AsyncStream<Bool>.makeStream()
    var sync = client(removal: { throw CounterRemovalError.nothingRemoved(POSIXError(.EIO)) })
    sync.isSynchronizing = { isSynchronizing }
    let store = makeStore(alert: .confirmRemoval, sync: sync)

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    await store.receive(\.sync.removalEnded, .nothingRemoved) {
      $0.alert = .removalFailed
      $0.isRemoving = false
    }
    synchronizing.yield(true)
    await store.receive(\.sync.synchronizingChanged) {
      $0.sync.isSynchronizing = true
      $0.sync.reported = .syncing
      $0.sync.reportCount = 1
    }
    synchronizing.finish()
    await store.finish()

    #expect(reported.value == [.syncing])
  }

  @Test func aQuestionDuringARemovalDoesNotShow() async {
    let question = CounterAccountQuestion(change: .signOut)
    saved.setValue(question)
    let (questions, asked) = AsyncStream<CounterAccountQuestion>.makeStream()
    let (proceed, letRemovalEnd) = AsyncStream<Void>.makeStream()
    var sync = client(questions: questions)
    sync.removeLocalData = { [calls] in
      calls.withValue { $0.append("removeLocalData") }
      for await _ in proceed { break }
    }
    let store = makeStore(alert: .confirmRemoval, sync: sync)

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    // The list appears again, with the question still saved, and a new question comes.
    await store.send(.view(.task))
    await store.receive(\.sync.accountQuestionOpened)
    asked.yield(CounterAccountQuestion(change: .switchAccounts))
    await store.receive(\.sync.accountQuestionOpened)
    asked.finish()
    letRemovalEnd.yield()
    await store.receive(\.sync.removalEnded, .removed) {
      $0.isRemoving = false
    }
    await store.finish()

    #expect(calls.value == ["removeLocalData", "closeQuestion"])
  }

  @Test func aSecondRemoveDuringARemovalDoesNothing() async {
    saved.setValue(CounterAccountQuestion(change: .signOut))
    let store = makeStore(alert: .confirmRemoval, isRemoving: true, sync: client())

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
    }
    await store.finish()

    #expect(calls.value == [])
  }

  @Test func aRemovalWithAnUnknownOutcomeSaysNothing() async {
    let question = CounterAccountQuestion(change: .signOut)
    saved.setValue(question)
    let store = makeStore(alert: .confirmRemoval, sync: client(removal: { throw POSIXError(.EIO) }))

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    await store.receive(\.sync.removalEnded, .unknown) {
      $0.isRemoving = false
    }
    await store.finish()

    #expect(calls.value == ["removeLocalData"])
    #expect(saved.value == question)
  }

  @Test func aFailedBackupRemovesNothing() async {
    let question = CounterAccountQuestion(change: .signOut)
    saved.setValue(question)
    let store = makeStore(
      alert: .confirmRemoval,
      sync: client(removal: { throw CounterRemovalError.nothingRemoved(POSIXError(.EIO)) })
    )

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    await store.receive(\.sync.removalEnded, .nothingRemoved) {
      $0.alert = .removalFailed
      $0.isRemoving = false
    }
    await store.finish()

    #expect(calls.value == ["removeLocalData"])
    #expect(saved.value == question)
  }

  @Test func theFailureSaysNothingWasRemoved() {
    let alert = AlertState<RootFeature.Action.Alert>.removalFailed

    #expect(String(state: alert.title) == "Could not remove the counters")
    #expect(
      alert.message.map { String(state: $0) }
        == "Nothing was removed. Your counters are still on this device."
    )
  }

  @Test func aQuestionWhileOpenShowsAtOnce() async {
    let (questions, asked) = AsyncStream<CounterAccountQuestion>.makeStream()
    let store = makeStore(sync: client(questions: questions))

    await store.send(.view(.task))
    asked.yield(CounterAccountQuestion(change: .switchAccounts))
    await store.receive(\.sync.accountQuestionOpened) {
      $0.alert = .accountQuestion(CounterAccountQuestion(change: .switchAccounts))
    }
    asked.finish()
    await store.finish()
  }

  @Test func aNewQuestionLeavesTheAlertThatShows() async {
    let store = makeStore(alert: .confirmRemoval, sync: client())

    await store.send(.sync(.accountQuestionOpened(CounterAccountQuestion(change: .switchAccounts))))
  }

  @Test func aClosedQuestionDoesNotShowAgain() async {
    saved.setValue(CounterAccountQuestion(change: .signOut))
    let first = makeStore(sync: client())
    await first.send(.view(.task))
    await first.receive(\.sync.accountQuestionOpened) {
      $0.alert = .accountQuestion(CounterAccountQuestion(change: .signOut))
    }
    await first.send(.alert(.presented(.keepTapped))) {
      $0.alert = nil
    }
    await first.finish()

    // The next open.
    let next = makeStore(sync: client())
    await next.send(.view(.task))
    await next.finish()

    #expect(calls.value == ["closeQuestion"])
  }

  @Test func noEngineAsksNothing() async {
    // Every other endpoint fails the test that calls it.
    var sync = CounterSyncClient()
    sync.engineStatus = { .off }
    let store = makeStore(sync: sync)

    await store.send(.view(.task))
    await store.finish()
  }
}
