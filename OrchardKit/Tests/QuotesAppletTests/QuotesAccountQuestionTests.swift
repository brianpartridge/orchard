import AppletKit
import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import Platform
@testable import QuotesApplet

/// The question that Quotes' root asks after a change of the iCloud account,
/// from a fake sync client that keeps the question in memory.
@MainActor
@Suite struct QuotesAccountQuestionTests {
  let database: DatabaseQueue
  /// The question that the fake client keeps, as Quotes' suite would.
  let saved = LockIsolated<QuotesAccountQuestion?>(nil)
  /// Each call to the fake client that changes something, in order.
  let calls = LockIsolated<[String]>([])
  /// Each status that the root gave the shell, in order.
  let reported = LockIsolated<[AppletSyncStatus]>([])

  static let quote = Quote(
    id: "eliot-middlemarch-02",
    text: "What do we live for, if it is not to make life less difficult to each other?",
    author: "George Eliot",
    work: "Middlemarch",
    year: 1871,
    source: ""
  )

  init() throws {
    database = try migratedDatabase()
  }

  /// A client with an engine, which keeps the question in ``saved`` and logs
  /// each call in ``calls``. Its explicit sync ends with the root, so it
  /// reports no status.
  ///
  /// - Parameters:
  ///   - questions: The questions that come while Quotes is open.
  ///   - removal: What the removal does after it is logged.
  func client(
    questions: AsyncStream<QuotesAccountQuestion> = .finished,
    removal: @escaping @Sendable () throws -> Void = {}
  ) -> QuotesSyncClient {
    var client = QuotesSyncClient.runningWithNothingToDo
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

  func makeStore(
    _ state: RootFeature.State = RootFeature.State(databaseStatus: .open),
    sync: QuotesSyncClient
  ) -> TestStoreOf<RootFeature> {
    TestStore(initialState: state) {
      RootFeature()
    } withDependencies: { [database, reported] in
      $0.defaultDatabase = database
      $0.quotesDatabaseStatus = .open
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

  /// The root with `alert` over it.
  func state(
    alert: AlertState<RootFeature.Action.Alert>?,
    isRemoving: Bool = false
  ) -> RootFeature.State {
    var state = RootFeature.State(databaseStatus: .open)
    state.alert = alert
    state.isRemoving = isRemoving
    return state
  }

  @Test func anOpenQuestionShowsOnAppear() async {
    saved.setValue(QuotesAccountQuestion(change: .signOut))
    let store = makeStore(sync: client())

    await store.send(.view(.task))
    await store.receive(\.sync.accountQuestionOpened) {
      $0.alert = .accountQuestion(QuotesAccountQuestion(change: .signOut))
    }
    await store.finish()

    #expect(calls.value == [])
  }

  @Test func aChangeOfAccountHasItsOwnTitle() {
    let signOut = AlertState<RootFeature.Action.Alert>.accountQuestion(
      QuotesAccountQuestion(change: .signOut)
    )
    let switchAccounts = AlertState<RootFeature.Action.Alert>.accountQuestion(
      QuotesAccountQuestion(change: .switchAccounts)
    )

    #expect(String(state: signOut.title) == "You signed out of iCloud")
    #expect(String(state: switchAccounts.title) == "The iCloud account changed")
    #expect(
      signOut.message.map { String(state: $0) }
        == "Your favorites are still on this device. The copy in iCloud does not change."
    )
  }

  @Test func keepIsTheDefault() throws {
    let alert = AlertState<RootFeature.Action.Alert>.accountQuestion(QuotesAccountQuestion(change: .signOut))

    let keep = try #require(alert.buttons.first)
    #expect(keep.role == .cancel)
    #expect(String(state: keep.label) == "Keep on This Device")
    let remove = try #require(alert.buttons.last)
    #expect(remove.role == .destructive)
    #expect(String(state: remove.label) == "Remove from This Device…")
    #expect(alert.buttons.count == 2)
  }

  @Test func theSecondAlertSaysThatTheDaysStay() throws {
    let alert = AlertState<RootFeature.Action.Alert>.confirmRemoval

    #expect(String(state: alert.title) == "Remove all favorites from this device?")
    #expect(
      alert.message.map { String(state: $0) }
        == "Your favorites go from this device. The quotes of past days stay. Quotes keeps a backup in its data, which you can export in Settings, Data."
    )
    let remove = try #require(alert.buttons.first)
    #expect(remove.role == .destructive)
    #expect(String(state: remove.label) == "Remove")
    let cancel = try #require(alert.buttons.last)
    #expect(cancel.role == .cancel)
    #expect(String(state: cancel.label) == "Cancel")
  }

  @Test func keepClosesTheQuestionAndChangesNothing() async {
    let question = QuotesAccountQuestion(change: .signOut)
    saved.setValue(question)
    let store = makeStore(state(alert: .accountQuestion(question)), sync: client())

    await store.send(.alert(.presented(.keepTapped))) {
      $0.alert = nil
    }
    await store.finish()

    #expect(saved.value == nil)
    #expect(calls.value == ["closeQuestion"])
  }

  @Test func removeAsksAgain() async {
    let question = QuotesAccountQuestion(change: .switchAccounts)
    saved.setValue(question)
    let store = makeStore(state(alert: .accountQuestion(question)), sync: client())

    await store.send(.alert(.presented(.removeTapped))) {
      $0.alert = .confirmRemoval
    }
    await store.finish()

    #expect(saved.value == question)
    #expect(calls.value == [])
  }

  @Test func cancelInTheSecondAlertKeeps() async {
    saved.setValue(QuotesAccountQuestion(change: .signOut))
    let store = makeStore(state(alert: .confirmRemoval), sync: client())

    await store.send(.alert(.presented(.keepTapped))) {
      $0.alert = nil
    }
    await store.finish()

    #expect(saved.value == nil)
    #expect(calls.value == ["closeQuestion"])
  }

  @Test func removeBacksUpThenRemoves() async throws {
    saved.setValue(QuotesAccountQuestion(change: .signOut))
    let day = try #require(QuoteDay("2026-12-11"))
    var initial = state(alert: .confirmRemoval)
    initial.today.page = TodayFeature.Page(
      day: day,
      isToday: true,
      isMorningQuoteOn: false,
      entry: TodayFeature.Entry(quote: Self.quote, isFavorite: true)
    )
    let store = makeStore(initial, sync: client())

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    await store.receive(\.sync.removalEnded, .removed) {
      $0.isRemoving = false
    }
    // The heart on Today follows the removal.
    await store.receive(\.today.favoritesRemoved) {
      $0.today.page?.entry?.isFavorite = false
    }
    await store.receive(\.history.favoritesRemoved)
    await store.finish()

    // The removal writes the backup first, as `removalWritesTheSecondBackupFirst()` shows.
    #expect(calls.value == ["removeLocalData", "closeQuestion"])
    #expect(saved.value == nil)
  }

  @Test func aRemovalEmptiesTheFavoritesInHistory() async throws {
    let day = try #require(QuoteDay("2026-12-11"))
    let entry = HistoryFeature.Entry(
      id: .favorite(quoteID: Self.quote.id),
      day: day,
      quote: Self.quote,
      isFavorite: true
    )
    var initial = state(alert: .confirmRemoval)
    initial.history = HistoryFeature.State(
      isFavoritesOnly: true,
      entries: [entry],
      entriesAreFavoritesOnly: true
    )
    let store = makeStore(initial, sync: client())

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    await store.receive(\.sync.removalEnded, .removed) {
      $0.isRemoving = false
    }
    await store.receive(\.today.favoritesRemoved)
    await store.receive(\.history.favoritesRemoved) {
      $0.history.entries = []
    }
    await store.finish()

    #expect(store.state.history.emptyState == .noFavorites)
  }

  @Test func aRemovalTakesTheHeartsFromThePastDays() async throws {
    let day = try #require(QuoteDay("2026-12-11"))
    let entry = HistoryFeature.Entry(
      id: .day(UUID(1)),
      day: day,
      quote: Self.quote,
      isFavorite: true
    )
    var initial = state(alert: .confirmRemoval)
    initial.history = HistoryFeature.State(entries: [entry])
    let store = makeStore(initial, sync: client())

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    await store.receive(\.sync.removalEnded, .removed) {
      $0.isRemoving = false
    }
    await store.receive(\.today.favoritesRemoved)
    // The day stays, without its heart.
    await store.receive(\.history.favoritesRemoved) {
      $0.history.entries?[id: .day(UUID(1))]?.isFavorite = false
    }
    await store.finish()
  }

  @Test func afterARemovalTheEngineIsWatchedAgain() async {
    let (isSynchronizing, synchronizing) = AsyncStream<Bool>.makeStream()
    var sync = client()
    sync.isSynchronizing = { isSynchronizing }
    let store = makeStore(state(alert: .confirmRemoval), sync: sync)

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    await store.receive(\.sync.removalEnded, .removed) {
      $0.isRemoving = false
    }
    await store.receive(\.today.favoritesRemoved)
    await store.receive(\.history.favoritesRemoved)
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
    var sync = client(removal: { throw QuotesRemovalError.nothingRemoved(POSIXError(.EIO)) })
    sync.isSynchronizing = { isSynchronizing }
    let store = makeStore(state(alert: .confirmRemoval), sync: sync)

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
    let question = QuotesAccountQuestion(change: .signOut)
    saved.setValue(question)
    let (questions, asked) = AsyncStream<QuotesAccountQuestion>.makeStream()
    let (proceed, letRemovalEnd) = AsyncStream<Void>.makeStream()
    var sync = client(questions: questions)
    sync.removeLocalData = { [calls] in
      calls.withValue { $0.append("removeLocalData") }
      for await _ in proceed { break }
    }
    let store = makeStore(state(alert: .confirmRemoval), sync: sync)

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    // The root appears again, with the question still saved, and a new question comes.
    await store.send(.view(.task))
    await store.receive(\.sync.accountQuestionOpened)
    asked.yield(QuotesAccountQuestion(change: .switchAccounts))
    await store.receive(\.sync.accountQuestionOpened)
    asked.finish()
    letRemovalEnd.yield()
    await store.receive(\.sync.removalEnded, .removed) {
      $0.isRemoving = false
    }
    await store.receive(\.today.favoritesRemoved)
    await store.receive(\.history.favoritesRemoved)
    await store.finish()

    #expect(calls.value == ["removeLocalData", "closeQuestion"])
  }

  @Test func aSecondRemoveDuringARemovalDoesNothing() async {
    saved.setValue(QuotesAccountQuestion(change: .signOut))
    let store = makeStore(state(alert: .confirmRemoval, isRemoving: true), sync: client())

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
    }
    await store.finish()

    #expect(calls.value == [])
  }

  @Test func aRemovalWithAnUnknownOutcomeSaysNothing() async {
    let question = QuotesAccountQuestion(change: .signOut)
    saved.setValue(question)
    let store = makeStore(state(alert: .confirmRemoval), sync: client(removal: { throw POSIXError(.EIO) }))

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

  @Test func aFailedBackupRemovesNothing() async throws {
    let question = QuotesAccountQuestion(change: .signOut)
    saved.setValue(question)
    let day = try #require(QuoteDay("2026-12-11"))
    var initial = state(alert: .confirmRemoval)
    initial.today.page = TodayFeature.Page(
      day: day,
      isToday: true,
      isMorningQuoteOn: false,
      entry: TodayFeature.Entry(quote: Self.quote, isFavorite: true)
    )
    let store = makeStore(
      initial,
      sync: client(removal: { throw QuotesRemovalError.nothingRemoved(POSIXError(.EIO)) })
    )

    await store.send(.alert(.presented(.removeConfirmed))) {
      $0.alert = nil
      $0.isRemoving = true
    }
    // The heart stays.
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

    #expect(String(state: alert.title) == "Could not remove the favorites")
    #expect(
      alert.message.map { String(state: $0) }
        == "Nothing was removed. Your favorites are still on this device."
    )
  }

  @Test func aQuestionWhileOpenShowsAtOnce() async {
    let (questions, asked) = AsyncStream<QuotesAccountQuestion>.makeStream()
    let store = makeStore(sync: client(questions: questions))

    await store.send(.view(.task))
    asked.yield(QuotesAccountQuestion(change: .switchAccounts))
    await store.receive(\.sync.accountQuestionOpened) {
      $0.alert = .accountQuestion(QuotesAccountQuestion(change: .switchAccounts))
    }
    asked.finish()
    await store.finish()
  }

  @Test func aNewQuestionLeavesTheAlertThatShows() async {
    let store = makeStore(state(alert: .confirmRemoval), sync: client())

    await store.send(.sync(.accountQuestionOpened(QuotesAccountQuestion(change: .switchAccounts))))
  }

  @Test func aClosedQuestionDoesNotShowAgain() async {
    saved.setValue(QuotesAccountQuestion(change: .signOut))
    let first = makeStore(sync: client())
    await first.send(.view(.task))
    await first.receive(\.sync.accountQuestionOpened) {
      $0.alert = .accountQuestion(QuotesAccountQuestion(change: .signOut))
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
    var sync = QuotesSyncClient()
    sync.engineStatus = { .off }
    let store = makeStore(sync: sync)

    await store.send(.view(.task))
    await store.finish()
  }
}
