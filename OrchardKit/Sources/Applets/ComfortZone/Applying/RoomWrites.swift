import Foundation
import HomeKitClient

/// One write to a characteristic of an accessory.
struct PlannedWrite: Equatable, Sendable {
  var characteristicID: UUID
  var value: CharacteristicWrite
  var accessoryID: UUID
  /// The accessory's display name, to name it when its write fails.
  var accessoryDisplayName: String
}

/// The writes of one room, in order. They run one after another, so the
/// accessories that share a unit do not race each other.
struct RoomWrites: Equatable, Sendable {
  var roomID: UUID
  var writes: [PlannedWrite]
}
