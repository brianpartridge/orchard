import Foundation
import HomeKitClient

/// The kind of a node in the tree, in the order that sorts equal names.
enum TreeItemKind: String, Comparable, Sendable {
  case home
  case room
  case zone
  case accessory
  case service
  case characteristic

  /// The SF Symbol of the kind.
  var symbol: String {
    switch self {
    case .home: "house"
    case .room: "door.left.hand.open"
    case .zone: "square.stack.3d.up"
    case .accessory: "sensor"
    case .service: "gearshape.2"
    case .characteristic: "waveform.path"
    }
  }

  static func < (lhs: Self, rhs: Self) -> Bool {
    lhs.order < rhs.order
  }

  /// The place of the kind in the table of the plan, from the home down.
  private var order: Int {
    switch self {
    case .home: 0
    case .room: 1
    case .zone: 2
    case .accessory: 3
    case .service: 4
    case .characteristic: 5
    }
  }
}

/// One row of the tree, at one place in it. A room under the home and the
/// same room under a zone are two items, with two ids.
struct TreeItem: Equatable, Identifiable, Sendable {
  /// The path from the home: `<kind>-<UUID>` for each level, joined with `/`.
  let id: String
  let kind: TreeItemKind
  /// The id of the home, room, zone, accessory, service or characteristic.
  let nodeID: UUID
  /// The display name.
  let name: String
  /// A characteristic's value when HomeKit last gave the home, else `nil`.
  let value: CharacteristicValue?
  /// The children in display order, or `nil` when there are none, so the
  /// row shows no disclosure.
  let children: [TreeItem]?

  var symbol: String { kind.symbol }
}
