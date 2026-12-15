import Foundation

/// The usage limit of the Claude plan, such as the one for five hours or for a week.
enum UsageLimit {
  /// When the limit that stopped a run ends. Nothing when no limit stopped it.
  static func end(output: Data) -> Date? {
    struct Event: Decodable {
      struct Info: Decodable {
        var status: String
        var resetsAt: TimeInterval?
        /// Nothing when Claude refuses only one model, which needs usage credits.
        var rateLimitType: String?
      }
      var rateLimitInfo: Info
    }

    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    // The last event counts, because Claude can go on after a warning.
    let last = output.split(separator: UInt8(ascii: "\n"))
      .compactMap { try? decoder.decode(Event.self, from: $0).rateLimitInfo }
      .last
    guard let last, last.status == "rejected", last.rateLimitType != nil else { return nil }
    return last.resetsAt.map { Date(timeIntervalSince1970: $0) }
  }
}
