import Foundation
import URLRouting

/// One day of the Gregorian calendar, with the text form `2026-12-11`.
///
/// Each day has one quote. Links, the rows of `deliveries` and notification
/// ids use the text form. It sorts in date order, because the year always has
/// four digits.
struct QuoteDay: Hashable, Comparable, Sendable, CustomStringConvertible {
  let year: Int
  let month: Int
  let day: Int

  /// A day that exists, or `nil` for one such as 30 February. The year is
  /// between 1 and 9999, so its text form has four digits.
  init?(year: Int, month: Int, day: Int) {
    guard (1...9999).contains(year), (1...12).contains(month) else { return nil }
    guard (1...Self.length(ofMonth: month, in: year)).contains(day) else { return nil }
    self.year = year
    self.month = month
    self.day = day
  }

  /// The day of `date` in `timeZone`.
  ///
  /// The day is always Gregorian, also when the user's calendar is another
  /// one, because the text form is.
  init(_ date: Date, in timeZone: TimeZone) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let components = calendar.dateComponents([.year, .month, .day], from: date)
    // A Gregorian calendar always gives the three components, and they make a real day.
    self.year = components.year ?? 1
    self.month = components.month ?? 1
    self.day = components.day ?? 1
  }

  /// The first moment of this day in `timeZone`. It is midnight, or the first
  /// time after it when a daylight-saving change skips midnight.
  func start(in timeZone: TimeZone) -> Date? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
      return nil
    }
    return calendar.startOfDay(for: date)
  }

  /// The first moment of the day after the day of `date`, in `timeZone`: when
  /// a screen that shows today must move to the next day.
  static func nextStart(after date: Date, in timeZone: TimeZone) -> Date? {
    QuoteDay(date, in: timeZone).adding(days: 1)?.start(in: timeZone)
  }

  /// The day of the text form `2026-12-11`. Any other form gives `nil`.
  init?(_ text: some StringProtocol) {
    let parts = text.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3,
      let year = Self.number(parts[0], digits: 4),
      let month = Self.number(parts[1], digits: 2),
      let day = Self.number(parts[2], digits: 2)
    else { return nil }
    self.init(year: year, month: month, day: day)
  }

  /// The text form, such as `2026-12-11`.
  var description: String {
    func padded(_ number: Int, to digits: Int) -> String {
      let text = String(number)
      return String(repeating: "0", count: digits - text.count) + text
    }
    return "\(padded(year, to: 4))-\(padded(month, to: 2))-\(padded(day, to: 2))"
  }

  static func < (lhs: Self, rhs: Self) -> Bool {
    (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
  }

  /// The day `days` after this one, or before it when `days` is negative.
  /// `nil` when that day is outside the years 1 to 9999.
  func adding(days: Int) -> QuoteDay? {
    let (number, overflow) = dayNumber.addingReportingOverflow(days)
    guard !overflow else { return nil }
    return QuoteDay(dayNumber: number)
  }

  /// The number of days from this day to `other`. It is negative when `other`
  /// is earlier.
  func days(until other: QuoteDay) -> Int {
    other.dayNumber - dayNumber
  }

  /// The number of days since 1 January 1970, counted with integers only, so
  /// no calendar or time zone can change it. The method is Howard Hinnant's
  /// `days_from_civil`.
  private var dayNumber: Int {
    let shiftedYear = month <= 2 ? year - 1 : year
    let era = shiftedYear / 400
    let yearOfEra = shiftedYear - era * 400
    let shiftedMonth = month > 2 ? month - 3 : month + 9
    let dayOfYear = (153 * shiftedMonth + 2) / 5 + day - 1
    let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
    return era * 146_097 + dayOfEra - 719_468
  }

  /// The day `dayNumber` days after 1 January 1970, with Howard Hinnant's
  /// `civil_from_days`. `nil` outside the years 1 to 9999.
  private init?(dayNumber: Int) {
    // Year 1 starts 719,162 days before 1970, and year 9999 ends 2,932,896 days after it.
    guard (-719_162...2_932_896).contains(dayNumber) else { return nil }
    let shifted = dayNumber + 719_468
    let era = shifted / 146_097
    let dayOfEra = shifted - era * 146_097
    let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
    let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
    let shiftedMonth = (5 * dayOfYear + 2) / 153
    let day = dayOfYear - (153 * shiftedMonth + 2) / 5 + 1
    let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
    let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
    self.init(year: year, month: month, day: day)
  }

  /// A number written with exactly `digits` ASCII digits.
  private static func number(_ text: some StringProtocol, digits: Int) -> Int? {
    guard text.utf8.count == digits, text.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else {
      return nil
    }
    return Int(text)
  }

  private static func length(ofMonth month: Int, in year: Int) -> Int {
    switch month {
    case 2:
      let isLeap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
      return isLeap ? 29 : 28
    case 4, 6, 9, 11:
      return 30
    default:
      return 31
    }
  }
}

extension QuoteDay: Codable {
  /// Stored as its text form, such as `"2026-12-11"`.
  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let text = try container.decode(String.self)
    guard let day = QuoteDay(text) else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "\(text) is not a day")
    }
    self = day
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(description)
  }
}

extension QuoteDay {
  /// Converts a path component such as `2026-12-11` to a day and back. A day
  /// that does not exist, or any other form, is not recognised.
  struct LinkConversion: Conversion {
    struct NotADay: Error {}

    func apply(_ input: Substring) throws -> QuoteDay {
      guard let day = QuoteDay(input) else { throw NotADay() }
      return day
    }

    func unapply(_ output: QuoteDay) -> Substring {
      Substring(output.description)
    }
  }
}

extension Conversion where Self == QuoteDay.LinkConversion {
  /// Converts a path component such as `2026-12-11` to a ``QuoteDay`` and back.
  static var quoteDay: Self { Self() }
}
