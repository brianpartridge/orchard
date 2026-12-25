import Foundation
import Testing

@testable import QuotesApplet

/// The window in New York, which moves its clocks forward on 14 March 2027
/// and back on 7 November 2027, both at 02:00.
@Suite
struct DeliveryPlannerTests {
  let newYork = TimeZone(identifier: "America/New_York")!
  let eight = DeliveryTime(hour: 8, minute: 0)!

  /// A Gregorian calendar in another time zone, so the planner must use the
  /// time zone it gets, not the calendar's.
  var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return calendar
  }

  func window(at now: String, time: DeliveryTime? = nil) throws -> [PlannedDelivery] {
    DeliveryPlanner.window(at: try .utc(now), time: time ?? eight, calendar: calendar, timeZone: newYork)
  }

  func components(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> DateComponents {
    DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
  }

  @Test
  func startsTodayBeforeTheDeliveryTime() throws {
    // 07:59 in New York.
    let window = try window(at: "2026-12-11T12:59:00.000")

    #expect(
      window.map(\.day.description) == [
        "2026-12-11", "2026-12-12", "2026-12-13", "2026-12-14", "2026-12-15", "2026-12-16", "2026-12-17",
        "2026-12-18", "2026-12-19", "2026-12-20", "2026-12-21", "2026-12-22", "2026-12-23", "2026-12-24",
      ]
    )
    #expect(
      window.first
        == PlannedDelivery(
          day: QuoteDay("2026-12-11")!,
          scheduledAt: try .utc("2026-12-11T13:00:00.000"),
          dateComponents: components(2026, 12, 11, 8, 0)
        )
    )
    #expect(
      window.last
        == PlannedDelivery(
          day: QuoteDay("2026-12-24")!,
          scheduledAt: try .utc("2026-12-24T13:00:00.000"),
          dateComponents: components(2026, 12, 24, 8, 0)
        )
    )
  }

  @Test
  func startsTomorrowAfterIt() throws {
    // 08:01 in New York.
    let window = try window(at: "2026-12-11T13:01:00.000")

    #expect(
      window.map(\.day.description) == [
        "2026-12-12", "2026-12-13", "2026-12-14", "2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18",
        "2026-12-19", "2026-12-20", "2026-12-21", "2026-12-22", "2026-12-23", "2026-12-24", "2026-12-25",
      ]
    )
    #expect(window.first?.scheduledAt == (try .utc("2026-12-12T13:00:00.000")))
  }

  @Test
  func atTheDeliveryTimeStartsTomorrow() throws {
    // 08:00 in New York: today's notification is due now, so it is no longer ahead.
    let window = try window(at: "2026-12-11T13:00:00.000")

    #expect(window.count == 14)
    #expect(window.first?.day == QuoteDay("2026-12-12"))
  }

  @Test
  func keepsTheLocalTimeInTheSpringChange() throws {
    // Noon on 8 March in New York.
    let window = try window(at: "2027-03-08T17:00:00.000")

    #expect(window.map(\.day.description).first == "2027-03-09")
    #expect(window.map(\.day.description).last == "2027-03-22")
    #expect(window.map(\.dateComponents.hour) == Array(repeating: 8, count: 14))
    #expect(window.map(\.dateComponents.minute) == Array(repeating: 0, count: 14))
    // 08:00 is 13:00 in UTC before the change, and 12:00 after it.
    #expect(
      window[4]
        == PlannedDelivery(
          day: QuoteDay("2027-03-13")!,
          scheduledAt: try .utc("2027-03-13T13:00:00.000"),
          dateComponents: components(2027, 3, 13, 8, 0)
        )
    )
    #expect(
      window[5]
        == PlannedDelivery(
          day: QuoteDay("2027-03-14")!,
          scheduledAt: try .utc("2027-03-14T12:00:00.000"),
          dateComponents: components(2027, 3, 14, 8, 0)
        )
    )
  }

  @Test
  func keepsTheLocalTimeInTheAutumnChange() throws {
    // Noon on 1 November in New York.
    let window = try window(at: "2027-11-01T16:00:00.000")

    #expect(window.map(\.day.description).first == "2027-11-02")
    #expect(window.map(\.day.description).last == "2027-11-15")
    #expect(window.map(\.dateComponents.hour) == Array(repeating: 8, count: 14))
    #expect(window.map(\.dateComponents.minute) == Array(repeating: 0, count: 14))
    // 08:00 is 12:00 in UTC before the change, and 13:00 after it.
    #expect(
      window[4]
        == PlannedDelivery(
          day: QuoteDay("2027-11-06")!,
          scheduledAt: try .utc("2027-11-06T12:00:00.000"),
          dateComponents: components(2027, 11, 6, 8, 0)
        )
    )
    #expect(
      window[5]
        == PlannedDelivery(
          day: QuoteDay("2027-11-07")!,
          scheduledAt: try .utc("2027-11-07T13:00:00.000"),
          dateComponents: components(2027, 11, 7, 8, 0)
        )
    )
  }

  @Test
  func aMissingLocalTimeMovesForward() throws {
    // 02:30 does not exist on 14 March 2027 in New York: the clocks go from 02:00 to 03:00.
    let window = try window(at: "2027-03-13T17:00:00.000", time: DeliveryTime(hour: 2, minute: 30)!)

    #expect(
      window[0]
        == PlannedDelivery(
          day: QuoteDay("2027-03-14")!,
          scheduledAt: try .utc("2027-03-14T07:30:00.000"),
          dateComponents: components(2027, 3, 14, 3, 30)
        )
    )
    #expect(
      window[1]
        == PlannedDelivery(
          day: QuoteDay("2027-03-15")!,
          scheduledAt: try .utc("2027-03-15T06:30:00.000"),
          dateComponents: components(2027, 3, 15, 2, 30)
        )
    )
  }

  @Test
  func aRepeatedLocalTimeFiresTheFirstTime() throws {
    // 01:30 happens twice on 7 November 2027 in New York, first in summer time.
    let window = try window(at: "2027-11-06T16:00:00.000", time: DeliveryTime(hour: 1, minute: 30)!)

    #expect(
      window[0]
        == PlannedDelivery(
          day: QuoteDay("2027-11-07")!,
          scheduledAt: try .utc("2027-11-07T05:30:00.000"),
          dateComponents: components(2027, 11, 7, 1, 30)
        )
    )
  }

  @Test
  func aTimeOutsideTheDayIsRefused() {
    #expect(DeliveryTime(hour: 24, minute: 0) == nil)
    #expect(DeliveryTime(hour: 8, minute: 60) == nil)
    #expect(DeliveryTime(hour: -1, minute: 0) == nil)
    #expect(DeliveryTime(hour: 23, minute: 59) != nil)
  }
}
