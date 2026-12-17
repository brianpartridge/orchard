import Foundation

/// How much of one usage window of the Claude plan is used, such as the one for five hours.
public struct UsageWindow: Codable, Equatable, Sendable {
  /// Such as `five_hour` or `seven_day`.
  public var name: String
  /// From 0 to 1.
  public var utilization: Double
  public var resetsAt: Date

  public init(name: String, utilization: Double, resetsAt: Date) {
    self.name = name
    self.utilization = utilization
    self.resetsAt = resetsAt
  }
}

/// The usage limit of the Claude plan, such as the one for five hours or for a week.
enum UsageLimit {
  private struct Event: Decodable {
    struct Info: Decodable {
      struct Window: Decodable {
        var utilization: Double
        var resetsAt: TimeInterval
      }
      var status: String
      var resetsAt: TimeInterval?
      /// Nothing when Claude refuses only one model, which needs usage credits.
      var rateLimitType: String?
      var unifiedWindows: [String: Window]?
    }
    var rateLimitInfo: Info
  }

  private static func events(_ output: Data) -> [Event.Info] {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    // A line with no brace is no event. A log can have millions of them, and a failed
    // decode costs much more than this check.
    return output.split(separator: UInt8(ascii: "\n"))
      .filter { $0.contains(UInt8(ascii: "{")) }
      .compactMap { try? decoder.decode(Event.self, from: $0).rateLimitInfo }
  }

  /// When the limit that stopped a run ends. Nothing when no limit stopped it.
  static func end(output: Data) -> Date? {
    // The last event counts, because Claude can go on after a warning.
    guard let last = events(output).last, last.status == "rejected", last.rateLimitType != nil
    else { return nil }
    return last.resetsAt.map { Date(timeIntervalSince1970: $0) }
  }

  /// The newest use of each window that the output tells. Nothing when it tells none.
  static func windows(output: Data) -> [UsageWindow]? {
    guard let windows = events(output).last(where: { $0.unifiedWindows != nil })?.unifiedWindows
    else { return nil }
    return windows.map {
      UsageWindow(
        name: $0.key,
        utilization: $0.value.utilization,
        resetsAt: Date(timeIntervalSince1970: $0.value.resetsAt)
      )
    }
    .sorted { $0.name < $1.name }
  }
}
