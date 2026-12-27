import Foundation

/// One notification of the window: its day, when it is due, and the trigger
/// that the system matches.
struct PlannedDelivery: Equatable, Sendable {
  let day: QuoteDay
  /// The moment the notification is due, kept in the `deliveries` row.
  let scheduledAt: Date
  /// The year, month, day, hour and minute of `scheduledAt` in the calendar,
  /// with no time zone, so the trigger follows the device's time zone.
  let dateComponents: DateComponents
}

/// Plans the window of the next daily notifications. It is pure: everything
/// it needs comes in as arguments.
enum DeliveryPlanner {
  /// The number of days in the window, Quotes' notification budget.
  static let windowLength = 14

  /// The next ``windowLength`` deliveries at `time`, after `now`.
  ///
  /// The window starts today when today's delivery is still ahead, and
  /// tomorrow when it is due now or has passed. Each day is computed in
  /// `calendar` with `timeZone`, so the local time stays the same across a
  /// daylight-saving change. A time that the change skips moves forward by
  /// the length of the gap, such as 02:30 to 03:30. A time that happens twice
  /// uses the first.
  static func window(
    at now: Date,
    time: DeliveryTime,
    calendar: Calendar,
    timeZone: TimeZone
  ) -> [PlannedDelivery] {
    var calendar = calendar
    calendar.timeZone = timeZone
    let today = calendar.startOfDay(for: now)
    var window: [PlannedDelivery] = []
    // One day more than the window, because today may already have passed.
    for offset in 0...windowLength where window.count < windowLength {
      guard
        let date = calendar.date(byAdding: .day, value: offset, to: today),
        let delivery = delivery(on: date, at: time, in: calendar),
        delivery.scheduledAt > now
      else { continue }
      window.append(delivery)
    }
    return window
  }

  /// The delivery at `time` on the day of `date` in `timeZone`, also when it
  /// has passed.
  static func delivery(on date: Date, at time: DeliveryTime, calendar: Calendar, timeZone: TimeZone)
    -> PlannedDelivery?
  {
    var calendar = calendar
    calendar.timeZone = timeZone
    return delivery(on: date, at: time, in: calendar)
  }

  /// The delivery at `time` on the day of `date`.
  private static func delivery(on date: Date, at time: DeliveryTime, in calendar: Calendar)
    -> PlannedDelivery?
  {
    var components = calendar.dateComponents([.era, .year, .month, .day], from: date)
    components.hour = time.hour
    components.minute = time.minute
    // Foundation moves a time inside a daylight-saving gap forward by the
    // gap, and picks the first of a time that happens twice.
    guard let scheduledAt = calendar.date(from: components) else { return nil }
    return PlannedDelivery(
      day: QuoteDay(scheduledAt, in: calendar.timeZone),
      scheduledAt: scheduledAt,
      dateComponents: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: scheduledAt)
    )
  }
}
