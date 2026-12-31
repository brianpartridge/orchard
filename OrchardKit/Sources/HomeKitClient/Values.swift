import Foundation

// HomeKit's classes as Sendable values. No HomeKit class leaves the module.
// Lists keep HomeKit's order; an applet sorts what it shows.

/// One home, with everything in it.
public struct Home: Equatable, Sendable {
  public var id: UUID
  public var name: String
  public var isPrimary: Bool
  public var currentUserName: String?
  public var rooms: [Room]
  public var zones: [Zone]
  /// Every accessory of the home, also those in no room.
  public var accessories: [Accessory]

  public init(
    id: UUID,
    name: String,
    isPrimary: Bool,
    currentUserName: String?,
    rooms: [Room],
    zones: [Zone],
    accessories: [Accessory]
  ) {
    self.id = id
    self.name = name
    self.isPrimary = isPrimary
    self.currentUserName = currentUserName
    self.rooms = rooms
    self.zones = zones
    self.accessories = accessories
  }
}

/// A room, with the ids of its accessories in ``Home/accessories``.
public struct Room: Equatable, Sendable {
  public var id: UUID
  public var name: String
  public var accessoryIDs: [UUID]

  public init(id: UUID, name: String, accessoryIDs: [UUID]) {
    self.id = id
    self.name = name
    self.accessoryIDs = accessoryIDs
  }
}

/// A zone, with the ids of its rooms in ``Home/rooms``.
public struct Zone: Equatable, Sendable {
  public var id: UUID
  public var name: String
  public var roomIDs: [UUID]

  public init(id: UUID, name: String, roomIDs: [UUID]) {
    self.id = id
    self.name = name
    self.roomIDs = roomIDs
  }
}

/// An accessory and its services.
public struct Accessory: Equatable, Sendable {
  public var id: UUID
  public var name: String
  public var manufacturer: String?
  public var model: String?
  public var firmwareVersion: String?
  /// HomeKit's localized description of the accessory's category.
  public var category: String
  public var isReachable: Bool
  public var isBridged: Bool
  public var isBlocked: Bool
  /// The room in ``Home/rooms`` that lists the accessory, if one does.
  public var roomID: UUID?
  public var services: [Service]

  public init(
    id: UUID,
    name: String,
    manufacturer: String?,
    model: String?,
    firmwareVersion: String?,
    category: String,
    isReachable: Bool,
    isBridged: Bool,
    isBlocked: Bool,
    roomID: UUID?,
    services: [Service]
  ) {
    self.id = id
    self.name = name
    self.manufacturer = manufacturer
    self.model = model
    self.firmwareVersion = firmwareVersion
    self.category = category
    self.isReachable = isReachable
    self.isBridged = isBridged
    self.isBlocked = isBlocked
    self.roomID = roomID
    self.services = services
  }
}

/// A service of an accessory and its characteristics.
public struct Service: Equatable, Sendable {
  public var id: UUID
  public var name: String
  public var serviceType: String
  public var isPrimary: Bool
  public var isUserInteractive: Bool
  public var characteristics: [Characteristic]
  /// The kind, for the types that Comfort Zone uses, else `nil`.
  public var kind: ServiceKind?

  public init(
    id: UUID,
    name: String,
    serviceType: String,
    isPrimary: Bool,
    isUserInteractive: Bool,
    characteristics: [Characteristic],
    kind: ServiceKind? = nil
  ) {
    self.id = id
    self.name = name
    self.serviceType = serviceType
    self.isPrimary = isPrimary
    self.isUserInteractive = isUserInteractive
    self.characteristics = characteristics
    self.kind = kind
  }
}

/// A characteristic of a service.
public struct Characteristic: Equatable, Sendable {
  public var id: UUID
  public var localizedDescription: String
  public var characteristicType: String
  public var metadata: CharacteristicMetadata
  public var properties: CharacteristicProperties
  /// HomeKit's value when it last gave the home. A watch gives newer ones.
  public var value: CharacteristicValue?
  /// The kind, for the types that Comfort Zone uses, else `nil`.
  public var kind: CharacteristicKind?

  public init(
    id: UUID,
    localizedDescription: String,
    characteristicType: String,
    metadata: CharacteristicMetadata,
    properties: CharacteristicProperties,
    value: CharacteristicValue?,
    kind: CharacteristicKind? = nil
  ) {
    self.id = id
    self.localizedDescription = localizedDescription
    self.characteristicType = characteristicType
    self.metadata = metadata
    self.properties = properties
    self.value = value
    self.kind = kind
  }
}

/// What HomeKit says about the values of a characteristic.
public struct CharacteristicMetadata: Equatable, Sendable {
  public var format: String?
  public var units: String?
  public var manufacturerDescription: String?
  public var minimumValue: Double?
  public var maximumValue: Double?
  public var stepValue: Double?
  public var maxLength: Int?

  public init(
    format: String?,
    units: String?,
    manufacturerDescription: String?,
    minimumValue: Double?,
    maximumValue: Double?,
    stepValue: Double?,
    maxLength: Int?
  ) {
    self.format = format
    self.units = units
    self.manufacturerDescription = manufacturerDescription
    self.minimumValue = minimumValue
    self.maximumValue = maximumValue
    self.stepValue = stepValue
    self.maxLength = maxLength
  }
}

/// What can be done with a characteristic.
public struct CharacteristicProperties: Equatable, Sendable {
  public var isReadable: Bool
  public var isWritable: Bool
  public var supportsEventNotification: Bool
  public var isHidden: Bool

  public init(isReadable: Bool, isWritable: Bool, supportsEventNotification: Bool, isHidden: Bool) {
    self.isReadable = isReadable
    self.isWritable = isWritable
    self.supportsEventNotification = supportsEventNotification
    self.isHidden = isHidden
  }
}

/// Whether Orchard may read the user's Home data.
public enum HomeKitAccess: Equatable, Sendable {
  case authorized
  case denied
  case restricted
}

/// The homes, each time HomeKit gives them, with the access that Orchard has.
public struct HomesUpdate: Equatable, Sendable {
  public var access: HomeKitAccess
  public var homes: [Home]

  public init(access: HomeKitAccess, homes: [Home]) {
    self.access = access
    self.homes = homes
  }
}

/// A new value of one characteristic.
public struct CharacteristicUpdate: Equatable, Sendable {
  public var id: UUID
  public var value: CharacteristicValue

  public init(id: UUID, value: CharacteristicValue) {
    self.id = id
    self.value = value
  }
}
