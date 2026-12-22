import IssueReporting

/// An enum whose text is stored, in a database column or in an export.
///
/// A later build can add a case, and a new case needs no migration. So a build
/// can read text that it does not know: from a PR build that wrote a new case,
/// or, with sync, from a device with a newer build. That read must not fail,
/// and a save must not replace the text.
///
/// Every enum that is stored as text conforms from its first release:
///
/// ```swift
/// enum Priority: StoredEnum, QueryBindable {
///   case low, medium, high
///   case unknown(String)
///
///   static let allCases: [Priority] = [.low, .medium, .high]
///   static let fallback: Priority = .medium
///
///   var rawValue: String {
///     switch self {
///     case .low: "low"
///     case .medium: "medium"
///     case .high: "high"
///     case .unknown(let text): text
///     }
///   }
/// }
/// ```
///
/// - Show ``resolved``. Store and send the value itself, never `resolved`, so
///   that a form that loads an unknown value and saves it with no change writes
///   the same text.
/// - A new case goes into `allCases`. Never change the text of a known case.
/// - `Codable` comes from the standard library's `RawRepresentable` support, and
///   `QueryBindable` from StructuredQueries' support, so both use the text.
public protocol StoredEnum: RawRepresentable<String>, CaseIterable, Hashable, Codable, Sendable
where AllCases == [Self] {
  /// A value whose text this build does not know. The enum's
  /// `case unknown(String)` satisfies it.
  static func unknown(_ text: String) -> Self

  /// The known case that ``resolved`` shows for an unknown text. It must be one
  /// of `allCases`; ``resolved`` reports an issue when it is not.
  static var fallback: Self { get }

  /// The known cases only, so a picker never offers `unknown`.
  static var allCases: [Self] { get }

  /// Never fails: a text that matches no known case becomes `unknown(text)`.
  init(rawValue: String)
}

extension StoredEnum {
  public init(rawValue: String) {
    self = Self.allCases.first { $0.rawValue == rawValue } ?? .unknown(rawValue)
  }

  /// The known case with this value's text, or ``fallback``. For display only.
  public var resolved: Self {
    if let known = Self.allCases.first(where: { $0.rawValue == rawValue }) {
      return known
    }
    if let fallback = Self.allCases.first(where: { $0.rawValue == Self.fallback.rawValue }) {
      return fallback
    }
    reportIssue("The fallback of \(Self.self), \"\(Self.fallback.rawValue)\", is not a known case.")
    return Self.fallback
  }

  /// Compares the text, so `unknown("high")` equals `high`. A `switch` does not
  /// see this equality, so switch on ``resolved``.
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.rawValue == rhs.rawValue
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(rawValue)
  }
}
