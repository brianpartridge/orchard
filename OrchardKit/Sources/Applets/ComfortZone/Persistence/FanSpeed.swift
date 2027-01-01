import AppletKit
import SQLiteData

/// How fast the fans of a climate configuration run, as a preset stores it in
/// `fanSpeed`.
enum FanSpeed: StoredEnum, QueryBindable {
  case auto
  case low
  case medium
  case high
  case unknown(String)

  static let allCases: [FanSpeed] = [.auto, .low, .medium, .high]
  /// For display only. A preset with an unknown speed needs a newer version,
  /// and nothing applies it.
  static let fallback: FanSpeed = .medium

  var rawValue: String {
    switch self {
    case .auto: "auto"
    case .low: "low"
    case .medium: "medium"
    case .high: "high"
    case .unknown(let text): text
    }
  }
}
