import AppletKit
import Dependencies
import Foundation
import SQLiteData
import Testing

@testable import Platform
@testable import QuotesApplet

/// The scheduler in New York, on the in-memory notification center that
/// Platform's own tests use, so each test sees the requests as the system
/// keeps them, with their prefix.
@MainActor
@Suite
struct SchedulerTests {
  let newYork = TimeZone(identifier: "America/New_York")!
  let center = InMemoryNotificationCenter()
  /// Quotes' one turn, as the shell keeps it with Quotes' scope.
  let turn = NotificationTurn()
  /// The number of requests that Quotes gave the center, new or replacing.
  let adds = LockIsolated(0)
  /// Quotes' key-value suite, kept for the whole test.
  let store = quotesKeyValueStore()
  let database: DatabaseQueue
  /// One generator for the whole test, so a second run that inserted a row
  /// would show it with a new id.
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

  func turnOn(at hour: Int = 8, _ minute: Int = 0) throws {
    try store.set(
      DeliverySettings(isOn: true, time: #require(DeliveryTime(hour: hour, minute: minute))),
      forKey: DeliverySettings.key
    )
  }

  func turnOff() throws {
    try store.set(DeliverySettings(isOn: false), forKey: DeliverySettings.key)
  }

  func fill(
    at now: Date,
    quotes: [Quote]? = nil,
    databaseStatus: QuotesDatabaseStatus = .open,
    timeZone: TimeZone? = nil
  ) async throws {
    let quotes = quotes ?? [persuasion]
    let timeZone = timeZone ?? newYork
    try await withDependencies {
      $0.keyValueStore = store
      $0.notifications = quotesNotifications
      $0.defaultDatabase = database
      $0.quotesDatabaseStatus = databaseStatus
      $0.date.now = now
      $0.calendar = Calendar(identifier: .gregorian)
      $0.timeZone = timeZone
      $0.uuid = uuid
      $0.quoteProvider.quotes = { quotes }
      $0.withRandomNumberGenerator = WithRandomNumberGenerator(SeededGenerator(seed: 0))
    } operation: {
      try await DeliveryScheduler.fillWindow()
    }
  }

  func rows() throws -> [Delivery] {
    try database.read { try Delivery.order(by: \.date).fetchAll($0) }
  }

  /// The request of `date` at 08:00 in New York, with the Persuasion quote.
  func request(_ date: String, hour: Int = 8, minute: Int = 0) throws -> SystemNotificationRequest {
    let day = try #require(QuoteDay(date))
    return SystemNotificationRequest(
      identifier: "quotes.daily.\(date)",
      title: "Quote of the day",
      body: "We none of us expect to be in smooth water all our days. — Jane Austen",
      threadIdentifier: "quotes",
      categoryIdentifier: "",
      link: "orchard://quotes/day/\(date)",
      dateComponents: DateComponents(
        year: day.year,
        month: day.month,
        day: day.day,
        hour: hour,
        minute: minute
      )
    )
  }

  @Test
  func fillsFourteenDays() async throws {
    try turnOn()

    try await fill(at: noon)

    #expect(
      center.pending.map(\.identifier) == [
        "quotes.daily.2026-12-12", "quotes.daily.2026-12-13", "quotes.daily.2026-12-14",
        "quotes.daily.2026-12-15", "quotes.daily.2026-12-16", "quotes.daily.2026-12-17",
        "quotes.daily.2026-12-18", "quotes.daily.2026-12-19", "quotes.daily.2026-12-20",
        "quotes.daily.2026-12-21", "quotes.daily.2026-12-22", "quotes.daily.2026-12-23",
        "quotes.daily.2026-12-24", "quotes.daily.2026-12-25",
      ]
    )
    #expect(center.pending.first == (try request("2026-12-12")))
    #expect(center.pending.last == (try request("2026-12-25")))
    let rows = try rows()
    #expect(rows.map(\.date) == center.pending.map { String($0.identifier.dropFirst("quotes.daily.".count)) })
    #expect(rows.allSatisfy { $0.quoteID == "austen-persuasion-01" })
    #expect(
      rows.first
        == Delivery(
          id: UUID(0),
          date: "2026-12-12",
          quoteID: "austen-persuasion-01",
          scheduledAt: try .utc("2026-12-12T13:00:00.000")
        )
    )
  }

  @Test
  func aSecondRunAddsNothing() async throws {
    try turnOn()
    try await fill(at: noon)
    let pendingBefore = center.pending
    let rowsBefore = try rows()
    #expect(adds.value == 14)

    try await fill(at: noon.addingTimeInterval(60))

    #expect(adds.value == 14)
    #expect(center.pending == pendingBefore)
    #expect(try rows() == rowsBefore)
  }

  @Test
  func aDayWhoseQuoteLeftTheListGetsNoNotification() async throws {
    let gone = Delivery(
      id: UUID(100),
      date: "2026-12-15",
      quoteID: "gone-01",
      scheduledAt: try .utc("2026-12-15T13:00:00.000")
    )
    try await database.write { db in
      try Delivery.insert { gone }.execute(db)
    }
    try turnOn()

    try await fill(at: noon)

    #expect(center.pending.count == 13)
    #expect(!center.pending.map(\.identifier).contains("quotes.daily.2026-12-15"))
    #expect(center.pending.last == (try request("2026-12-25")))
    // The row keeps its quote.
    #expect(try rows().first { $0.date == "2026-12-15" }?.quoteID == "gone-01")
  }

  @Test
  func theWindowIsTheBudget() {
    #expect(DeliveryPlanner.windowLength == QuotesApplet.manifest.notificationBudget)
  }

  @Test
  func aNewTimeReplacesAll() async throws {
    try turnOn(at: 8, 0)
    try await fill(at: noon)
    let rowsBefore = try rows()

    try turnOn(at: 7, 30)
    try await fill(at: noon)

    #expect(center.pending.count == 14)
    #expect(center.pending.first == (try request("2026-12-12", hour: 7, minute: 30)))
    #expect(center.pending.last == (try request("2026-12-25", hour: 7, minute: 30)))
    #expect(center.pending.map(\.dateComponents?.hour) == Array(repeating: 7, count: 14))
    #expect(center.pending.map(\.dateComponents?.minute) == Array(repeating: 30, count: 14))
    // Each day keeps its row and its quote, with the new time.
    let rows = try rows()
    #expect(rows.map(\.id) == rowsBefore.map(\.id))
    #expect(rows.map(\.quoteID) == rowsBefore.map(\.quoteID))
    #expect(rows.first?.scheduledAt == (try .utc("2026-12-12T12:30:00.000")))
    #expect(rows.last?.scheduledAt == (try .utc("2026-12-25T12:30:00.000")))
  }

  @Test
  func offCancelsOnlyQuotes() async throws {
    try await gardenNotifications.schedule(
      AppletNotification(
        id: "water",
        title: "Water the garden",
        body: "",
        dateComponents: DateComponents(year: 2026, month: 12, day: 13, hour: 8, minute: 0),
        link: URL(string: "orchard://garden")!
      )
    )
    try turnOn()
    try await fill(at: noon)
    #expect(center.pending.count == 15)

    try turnOff()
    try await fill(at: noon)

    #expect(center.pending.map(\.identifier) == ["garden.water"])
    // The rows stay: a day keeps its quote if the notifications come back on.
    #expect(try rows().count == 14)
  }

  @Test
  func nothingIsScheduledByDefault() async throws {
    try await fill(at: noon)

    #expect(center.pending.isEmpty)
    #expect(try rows().isEmpty)
  }

  @Test
  func staysInsideTheBudget() async throws {
    // 09:00 in New York: the window is 12 to 25 December, the whole budget.
    let nine = try Date.utc("2026-12-11T14:00:00.000")
    try turnOn(at: 8, 0)
    try await fill(at: nine)
    #expect(center.pending.count == 14)

    // At 10:00 today's delivery is still ahead, so 11 December joins and 25
    // December leaves. The client refuses a 15th request, so the scheduler
    // must cancel first.
    try turnOn(at: 10, 0)
    try await fill(at: nine)

    #expect(
      Set(center.pending.map(\.identifier)) == [
        "quotes.daily.2026-12-11", "quotes.daily.2026-12-12", "quotes.daily.2026-12-13",
        "quotes.daily.2026-12-14", "quotes.daily.2026-12-15", "quotes.daily.2026-12-16",
        "quotes.daily.2026-12-17", "quotes.daily.2026-12-18", "quotes.daily.2026-12-19",
        "quotes.daily.2026-12-20", "quotes.daily.2026-12-21", "quotes.daily.2026-12-22",
        "quotes.daily.2026-12-23", "quotes.daily.2026-12-24",
      ]
    )

    // At 09:00 the next day, after 11 December was delivered, the window moves on by one.
    center.deliver("quotes.daily.2026-12-11")
    try await fill(at: nine.addingTimeInterval(24 * 60 * 60))

    #expect(
      Set(center.pending.map(\.identifier)) == [
        "quotes.daily.2026-12-12", "quotes.daily.2026-12-13", "quotes.daily.2026-12-14",
        "quotes.daily.2026-12-15", "quotes.daily.2026-12-16", "quotes.daily.2026-12-17",
        "quotes.daily.2026-12-18", "quotes.daily.2026-12-19", "quotes.daily.2026-12-20",
        "quotes.daily.2026-12-21", "quotes.daily.2026-12-22", "quotes.daily.2026-12-23",
        "quotes.daily.2026-12-24", "quotes.daily.2026-12-25",
      ]
    )
    #expect(center.delivered.map(\.identifier) == ["quotes.daily.2026-12-11"])
  }

  @Test
  func aLaterTimeTheSameDayKeepsTheDeliveredDay() async throws {
    // 07:00 in New York, before the delivery at 08:00: the window is 11 to 24 December.
    try turnOn(at: 8, 0)
    try await fill(at: try .utc("2026-12-11T12:00:00.000"))
    center.deliver("quotes.daily.2026-12-11")

    // At 09:00 the user picks 10:00, which is still ahead today.
    try turnOn(at: 10, 0)
    try await fill(at: try .utc("2026-12-11T14:00:00.000"))

    #expect(!center.pending.map(\.identifier).contains("quotes.daily.2026-12-11"))
    #expect(center.pending.first == (try request("2026-12-12", hour: 10)))
    #expect(center.pending.last == (try request("2026-12-24", hour: 10)))
    #expect(center.pending.count == 13)
    #expect(center.delivered.map(\.identifier) == ["quotes.daily.2026-12-11"])
    // The delivered day keeps its row and the time it was due.
    let today = try #require(try rows().first { $0.date == "2026-12-11" })
    #expect(today.scheduledAt == (try .utc("2026-12-11T13:00:00.000")))
  }

  @Test
  func aMoveWestKeepsTheDeliveredDay() async throws {
    // 07:00 in New York, before the delivery at 08:00.
    try turnOn(at: 8, 0)
    try await fill(at: try .utc("2026-12-11T12:00:00.000"))
    center.deliver("quotes.daily.2026-12-11")

    // At 08:30 in New York the device moves to Chicago, where it is 07:30,
    // so 08:00 today is ahead again.
    let chicago = try #require(TimeZone(identifier: "America/Chicago"))
    try await fill(at: try .utc("2026-12-11T13:30:00.000"), timeZone: chicago)

    #expect(!center.pending.map(\.identifier).contains("quotes.daily.2026-12-11"))
    #expect(center.pending.first == (try request("2026-12-12")))
    #expect(center.pending.count == 13)
    let today = try #require(try rows().first { $0.date == "2026-12-11" })
    #expect(today.scheduledAt == (try .utc("2026-12-11T13:00:00.000")))
  }

  @Test
  func offThenALaterTimeStillDeliversToday() async throws {
    // 07:00 in New York, before the delivery at 08:00.
    try turnOn(at: 8, 0)
    try await fill(at: try .utc("2026-12-11T12:00:00.000"))

    // At 07:30 the user turns it off, so today is cancelled before it fires.
    try turnOff()
    try await fill(at: try .utc("2026-12-11T12:30:00.000"))

    // At 08:30 the user turns it on at 09:00, still ahead today.
    try turnOn(at: 9, 0)
    try await fill(at: try .utc("2026-12-11T13:30:00.000"))

    #expect(center.pending.contains(try request("2026-12-11", hour: 9)))
    #expect(center.pending.count == 14)
  }

  @Test
  func anEarlierThenLaterTimeStillDeliversToday() async throws {
    // 07:00 in New York, before the delivery at 08:00.
    try turnOn(at: 8, 0)
    try await fill(at: try .utc("2026-12-11T12:00:00.000"))

    // The user picks 06:30, which has passed, so today leaves the window.
    try turnOn(at: 6, 30)
    try await fill(at: try .utc("2026-12-11T12:00:00.000"))
    #expect(!center.pending.map(\.identifier).contains("quotes.daily.2026-12-11"))

    // At 08:30 the user picks 09:00, still ahead today.
    try turnOn(at: 9, 0)
    try await fill(at: try .utc("2026-12-11T13:30:00.000"))

    #expect(center.pending.contains(try request("2026-12-11", hour: 9)))
    #expect(center.pending.count == 14)
  }

  @Test
  func eachNotificationLinksToItsDay() async throws {
    try turnOn()

    try await fill(at: noon)

    #expect(
      center.pending.map(\.link) == [
        "orchard://quotes/day/2026-12-12", "orchard://quotes/day/2026-12-13",
        "orchard://quotes/day/2026-12-14",
        "orchard://quotes/day/2026-12-15", "orchard://quotes/day/2026-12-16",
        "orchard://quotes/day/2026-12-17",
        "orchard://quotes/day/2026-12-18", "orchard://quotes/day/2026-12-19",
        "orchard://quotes/day/2026-12-20",
        "orchard://quotes/day/2026-12-21", "orchard://quotes/day/2026-12-22",
        "orchard://quotes/day/2026-12-23",
        "orchard://quotes/day/2026-12-24", "orchard://quotes/day/2026-12-25",
      ]
    )
    // The shell's router gives the link to Quotes, and Quotes opens that day.
    let link = try #require(center.pending.first?.link.flatMap(URL.init(string:)))
    guard case .applet(let applet, let request) = DeepLink(url: link) else {
      Issue.record("\(link) is not a link to an applet")
      return
    }
    #expect(applet == QuotesApplet.manifest.id)
    #expect(try QuotesRoute.router.parse(request) == .day(#require(QuoteDay("2026-12-12"))))
  }

  @Test
  func eachDayGetsItsOwnQuote() async throws {
    let middlemarch = Quote(
      id: "eliot-middlemarch-01",
      text: "What do we live for, if it is not to make life less difficult to each other?",
      author: "George Eliot",
      work: "Middlemarch",
      year: 1871,
      source: "https://www.gutenberg.org/ebooks/145"
    )
    try turnOn()

    try await fill(at: noon, quotes: [persuasion, middlemarch])

    // Two quotes take turns, so neighbouring days have different quotes.
    let rows = try rows()
    #expect(rows[0].quoteID != rows[1].quoteID)
    let bodies = [
      persuasion.id: "We none of us expect to be in smooth water all our days. — Jane Austen",
      middlemarch.id:
        "What do we live for, if it is not to make life less difficult to each other? — George Eliot",
    ]
    #expect(center.pending.map(\.body) == rows.map { bodies[$0.quoteID, default: ""] })
  }

  @Test
  func anUnavailableDatabaseSchedulesNothing() async throws {
    try turnOn()

    try await fill(at: noon, databaseStatus: .unavailable)

    #expect(center.pending.isEmpty)
    #expect(try rows().isEmpty)
  }

  @Test
  func anEmptyListSchedulesNothing() async throws {
    try turnOn()

    try await fill(at: noon, quotes: [])

    #expect(center.pending.isEmpty)
    #expect(try rows().isEmpty)
  }
}
