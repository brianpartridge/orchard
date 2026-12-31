import AppletKit
import SQLiteData

/// What the lights of a zone do together, as a preset stores it in `lightsMode`.
enum LightsMode: StoredEnum, QueryBindable {
  case off
  case on
  case dim
  case unknown(String)

  static let allCases: [LightsMode] = [.off, .on, .dim]
  /// For display only. A preset with an unknown mode needs a newer version,
  /// and nothing applies it.
  static let fallback: LightsMode = .on

  var rawValue: String {
    switch self {
    case .off: "off"
    case .on: "on"
    case .dim: "dim"
    case .unknown(let text): text
    }
  }
}
