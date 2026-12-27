import AppletKit
import ComposableArchitecture
import Foundation
import SQLiteData
import SwiftUI
import Testing

@testable import Platform
@testable import QuotesApplet

/// Each moment that tops up the window, on the in-memory notification center
/// that Platform's own tests use.
@MainActor
@Suite
struct TopUpTests {
  let newYork = TimeZone(identifier: "America/New_York")!
  let chicago = TimeZone(identifier: "America/Chicago")!
  let center = InMemoryNotificationCenter()
  /// Quotes' one turn, as the shell keeps it with Quotes' scope.
  let turn = NotificationTurn()
  /// The number of requests that Quotes gave the center, new or replacing.
  let adds = LockIsolated(0)
  /// Quotes' key-value suite, kept for the whole test.
  let suite = quotesKeyValueStore()
  let database: DatabaseQueue
  let uuid = UUIDGenerator.incrementing
  /// Noon on 11 December in New York, after that day's delivery at 08:00.
  let noon: Date

  let persuasion = Quote(
    id: "austen-persuasion-01",
    text: "We none of us expect to be in smooth water all our days.",
    author: "Jane Austen",
    work: "Persuasion",
    year: 1817,
    source: "https://www.gutenberg.org/ebooks/105.html.images"
  )

  /// The days of the window at noon in New York.
  let windowAtNoon = [
    "quotes.daily.2026-12-12", "quotes.daily.2026-12-13", "quotes.daily.2026-12-14",
    "quotes.daily.2026-12-15", "quotes.daily.2026-12-16", "quotes.daily.2026-12-17",
    "quotes.daily.2026-12-18", "quotes.daily.2026-12-19", "quotes.daily.2026-12-20",
    "quotes.daily.2026-12-21", "quotes.daily.2026-12-22", "quotes.daily.2026-12-23",
    "quotes.daily.2026-12-24", "quotes.daily.2026-12-25",
  ]

  init() throws {
    database = try migratedDatabase()
    noon = try .utc("2026-12-11T17:00:00.000")
  }

  /// Quotes' notifications, with its budget of 14, on `center`. It counts
  /// each request in `adds`.
  var quotesNotifications: NotificationClient {
    let system = center.center
    let counting = SystemNotificationCenter(
      add: { [adds] request in
        adds.withValue { $0 += 1 }
        try await system.add(request)
      },
      pending: system.pending,
      delivered: system.delivered,
      removePending: system.removePending,
      removeDelivered: system.removeDelivered
    )
    return .live(for: QuotesApplet.manifest, center: counting, turn: turn)
  }

  /// Another applet's notifications on the same center.
  var gardenNotifications: NotificationClient {
    .live(id: "garden", budget: 1, center: center.center, turn: NotificationTurn())
  }

  func turnOn() throws {
    try suite.set(DeliverySettings(isOn: true), forKey: DeliverySettings.key)
  }

  /// What Quotes' scope gives the scheduler, at `now` in `timeZone`.
  func scope(
    _ dependencies: inout DependencyValues,
    at now: Date,
    in timeZone: TimeZone,
    timeZoneChanges: AsyncStream<Void> = .finished
  ) {
    dependencies.keyValueStore = suite
    dependencies.notifications = quotesNotifications
    dependencies.defaultDatabase = database
    dependencies.quotesDatabaseStatus = .open
    dependencies.date.now = now
    dependencies.calendar = Calendar(identifier: .gregorian)
    dependencies.timeZone = timeZone
    dependencies.uuid = uuid
    dependencies.quoteProvider.quotes = { [persuasion] in [persuasion] }
    dependencies.withRandomNumberGenerator = WithRandomNumberGenerator(SeededGenerator(seed: 0))
    dependencies.timeZoneChanges.changes = { timeZoneChanges }
  }

  func makeStore(
    at now: Date? = nil,
    in timeZone: TimeZone? = nil,
    timeZoneChanges: AsyncStream<Void> = .finished
  ) -> TestStoreOf<RootFeature> {
    TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    } withDependencies: {
      scope(&$0, at: now ?? noon, in: timeZone ?? newYork, timeZoneChanges: timeZoneChanges)
    }
  }

  func refresh() async throws {
    try await withDependencies {
      scope(&$0, at: noon, in: newYork)
    } operation: {
      try await QuotesApplet.refresh(task: "refresh")
    }
  }

  func rows() throws -> [Delivery] {
    try database.read { try Delivery.order(by: \.date).fetchAll($0) }
  }

  @Test
  func openingFillsTheWindow() async throws {
    try turnOn()
    let store = makeStore()

    await store.send(.view(.task)).finish()

    #expect(center.pending.map(\.identifier) == windowAtNoon)
    #expect(try rows().count == 14)
  }

  @Test
  func theForegroundFillsTheWindow() async throws {
    try turnOn()
    let store = makeStore()

    await store.send(.view(.scenePhaseChanged(.background)))
    await store.send(.view(.scenePhaseChanged(.inactive)))
    #expect(center.pending.isEmpty)

    await store.send(.view(.scenePhaseChanged(.active))).finish()

    #expect(center.pending.map(\.identifier) == windowAtNoon)
  }

  @Test
  func aTimeZoneChangeFillsTheWindow() async throws {
    try turnOn()
    // 08:30 in New York, after today's delivery, so the window starts tomorrow.
    let now = try Date.utc("2026-12-11T13:30:00.000")
    let (changes, continuation) = AsyncStream.makeStream(of: Void.self)
    let store = makeStore(at: now, in: newYork, timeZoneChanges: changes)
    let task = await store.send(.view(.task))

    // The device moves to Chicago, where it is 07:30, so today's 08:00 is ahead.
    store.dependencies.timeZone = chicago
    continuation.yield()
    await store.receive(\.timeZoneChanged)
    continuation.finish()
    await task.finish()

    // The top-up in Chicago replaced the one in New York, whatever that did.
    // How far New York got decides the order of the requests, so compare sets.
    #expect(
      Set(center.pending.map(\.identifier)) == [
        "quotes.daily.2026-12-11", "quotes.daily.2026-12-12", "quotes.daily.2026-12-13",
        "quotes.daily.2026-12-14", "quotes.daily.2026-12-15", "quotes.daily.2026-12-16",
        "quotes.daily.2026-12-17", "quotes.daily.2026-12-18", "quotes.daily.2026-12-19",
        "quotes.daily.2026-12-20", "quotes.daily.2026-12-21", "quotes.daily.2026-12-22",
        "quotes.daily.2026-12-23", "quotes.daily.2026-12-24",
      ]
    )
    #expect(try rows().first?.scheduledAt == (try .utc("2026-12-11T14:00:00.000")))
  }

  @Test
  func aNewDeliveryTimeFillsTheWindow() async throws {
    try turnOn()
    let store = makeStore()
    await store.send(.view(.scenePhaseChanged(.active))).finish()

    try suite.set(
      DeliverySettings(isOn: true, time: #require(DeliveryTime(hour: 7, minute: 30))),
      forKey: DeliverySettings.key
    )
    await store.send(.settings(.delegate(.deliverySettingsChanged)))
    // Today reloads too. The window keeps its days, so today's new row gets the next id.
    await store.receive(\.today.deliverySettingsChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = TodayFeature.Page(
        day: try #require(QuoteDay("2026-12-11")),
        isToday: true,
        isMorningQuoteOn: true,
        entry: TodayFeature.Entry(deliveryID: UUID(14), quote: self.persuasion, isFavorite: false)
      )
    }
    await store.finish()

    #expect(center.pending.count == 14)
    #expect(center.pending.map(\.dateComponents?.hour) == Array(repeating: 7, count: 14))
    #expect(center.pending.map(\.dateComponents?.minute) == Array(repeating: 30, count: 14))
  }

  @Test
  func theRefreshTaskFillsTheWindow() async throws {
    let water = AppletNotification(
      id: "water",
      title: "Water the garden",
      body: "",
      dateComponents: DateComponents(year: 2026, month: 12, day: 13, hour: 8, minute: 0),
      link: URL(string: "orchard://garden")!
    )
    try await gardenNotifications.schedule(water)
    try turnOn()

    // No session: Orchard is not open, and the shell runs only the task.
    try await refresh()

    #expect(center.pending.map(\.identifier) == ["garden.water"] + windowAtNoon)
    #expect(try rows().count == 14)
  }

  @Test
  func anUnknownTaskDoesNothing() async throws {
    try turnOn()

    try await withDependencies {
      scope(&$0, at: noon, in: newYork)
    } operation: {
      try await QuotesApplet.refresh(task: "nope")
    }

    #expect(center.pending.isEmpty)
    #expect(try rows().isEmpty)
  }

  @Test
  func offSchedulesNothing() async throws {
    try turnOn()
    try await refresh()
    #expect(center.pending.count == 14)

    try suite.set(DeliverySettings(isOn: false), forKey: DeliverySettings.key)
    let store = makeStore()
    await store.send(.view(.task)).finish()
    await store.send(.view(.scenePhaseChanged(.active))).finish()
    await store.send(.settings(.delegate(.deliverySettingsChanged)))
    await store.receive(\.today.deliverySettingsChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = TodayFeature.Page(
        day: try #require(QuoteDay("2026-12-11")),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(deliveryID: UUID(14), quote: self.persuasion, isFavorite: false)
      )
    }
    await store.finish()
    try await refresh()

    #expect(center.pending.isEmpty)
    #expect(adds.value == 14)
  }

  @Test
  func twoTopUpsAtOnceGiveOneWindow() async throws {
    try turnOn()
    let store = makeStore()

    // The background refresh starts while the screen's top-up runs.
    let screen = await store.send(.view(.scenePhaseChanged(.active)))
    try await refresh()
    await screen.finish()

    #expect(center.pending.map(\.identifier) == windowAtNoon)
    // One top-up scheduled the window. The other found it whole.
    #expect(adds.value == 14)
    #expect(try rows().count == 14)
  }
}
