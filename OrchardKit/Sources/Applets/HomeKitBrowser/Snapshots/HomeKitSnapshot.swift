import Foundation

// The snapshot format of the old HomeKit Browser, field for field, so that a
// file from either app opens in the other. Users keep these files: never
// rename a field, change its type or make an optional field required.
//
// Each value is text, so that values of every type encode the same way. The
// ids are HomeKit's, which differ between devices on one iCloud account, so
// they join the parts of one snapshot and nothing else.

/// A home and its values at one time.
struct HomeKitSnapshot: Codable, Equatable, Sendable {
  let capturedAt: Date
  let appVersion: String
  let deviceLocalUUIDsNotice: String
  let home: HomeSnapshot

  /// The notice of the old app, word for word.
  static let notice =
    "HomeKit uniqueIdentifier values are device-local — do not use for cross-device joins."

  init(capturedAt: Date, appVersion: String, home: HomeSnapshot) {
    self.capturedAt = capturedAt
    self.appVersion = appVersion
    self.deviceLocalUUIDsNotice = Self.notice
    self.home = home
  }
}

struct HomeSnapshot: Codable, Equatable, Sendable {
  let name: String
  let uniqueIdentifier: String
  let isPrimary: Bool
  let currentUserName: String?
  let rooms: [RoomSnapshot]
  let zones: [ZoneSnapshot]
  let accessories: [AccessorySnapshot]
}

struct RoomSnapshot: Codable, Equatable, Sendable {
  let name: String
  let uniqueIdentifier: String
  let accessoryIdentifiers: [String]
}

struct ZoneSnapshot: Codable, Equatable, Sendable {
  let name: String
  let uniqueIdentifier: String
  let roomNames: [String]
}

struct AccessorySnapshot: Codable, Equatable, Sendable {
  let name: String
  let uniqueIdentifier: String
  let manufacturer: String?
  let model: String?
  let firmwareVersion: String?
  let category: String
  let isReachable: Bool
  let isBridged: Bool
  let isBlocked: Bool
  let roomName: String?
  let services: [ServiceSnapshot]
}

struct ServiceSnapshot: Codable, Equatable, Sendable {
  let name: String
  let uniqueIdentifier: String
  let serviceType: String
  let friendlyType: String
  let isPrimary: Bool
  let isUserInteractive: Bool
  let characteristics: [CharacteristicSnapshot]
}

struct CharacteristicSnapshot: Codable, Equatable, Sendable {
  let localizedDescription: String
  let uniqueIdentifier: String
  let characteristicType: String
  let value: String?
  let format: String?
  let units: String?
  let minimumValue: Double?
  let maximumValue: Double?
  let stepValue: Double?
  let maxLength: Int?
  let manufacturerDescription: String?
  /// `readable`, `writable`, `notify` and `hidden`, in this order, for each
  /// one that is true.
  let properties: [String]
}

/// The encoder and decoder of the old app.
enum HomeKitSnapshotEncoding {
  static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }

  static var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}
