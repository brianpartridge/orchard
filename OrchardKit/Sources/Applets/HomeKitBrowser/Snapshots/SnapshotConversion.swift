import Foundation
import HomeKitClient

/// Why a snapshot did not open.
enum SnapshotError: Error, Equatable, Sendable {
  /// The file could not be read, or the picker could not give it.
  case unreadable
  /// The file is not JSON in the snapshot format, or an id in it is not a UUID.
  case notASnapshot

  /// The reason, as the alert of a file that does not open gives it.
  var reason: LocalizedStringResource {
    switch self {
    case .unreadable:
      LocalizedStringResource(
        "The file could not be read.",
        bundle: .atURL(Bundle.module.bundleURL),
        comment: "HomeKit Browser: the reason that a snapshot file that could not be read does not open."
      )
    case .notASnapshot:
      LocalizedStringResource(
        "The file is not a HomeKit snapshot.",
        bundle: .atURL(Bundle.module.bundleURL),
        comment: "HomeKit Browser: the reason that a file that is not a snapshot does not open."
      )
    }
  }
}

/// Turns a home into a snapshot, as the old app captures one, and a snapshot
/// into a home, so the tree, search and details show it as a live home.
enum SnapshotConversion {
  /// The snapshot of `home`. Each characteristic's value is the newest one in
  /// `values`, else the one HomeKit gave with the home, else none.
  static func snapshot(
    of home: Home,
    values: [UUID: CharacteristicValue],
    capturedAt: Date,
    appVersion: String
  ) -> HomeKitSnapshot {
    HomeKitSnapshot(
      capturedAt: capturedAt,
      appVersion: appVersion,
      home: HomeSnapshot(
        name: home.name,
        uniqueIdentifier: home.id.uuidString,
        isPrimary: home.isPrimary,
        currentUserName: home.currentUserName,
        rooms: home.rooms.sorted(byName: \.name).map { room in
          RoomSnapshot(
            name: room.name,
            uniqueIdentifier: room.id.uuidString,
            accessoryIdentifiers: room.accessoryIDs.map(\.uuidString)
          )
        },
        zones: home.zones.sorted(byName: \.name).map { zone in
          ZoneSnapshot(
            name: zone.name,
            uniqueIdentifier: zone.id.uuidString,
            roomNames: zone.roomIDs
              .compactMap { id in home.rooms.first { $0.id == id }?.name }
              .sorted(byName: \.self)
          )
        },
        accessories: home.accessories.sorted(byName: \.name).map { accessory in
          snapshot(of: accessory, in: home, values: values)
        }
      )
    )
  }

  /// The home in `data`, a file in the snapshot format.
  static func home(from data: Data) throws(SnapshotError) -> Home {
    let snapshot: HomeKitSnapshot
    do {
      snapshot = try HomeKitSnapshotEncoding.decoder.decode(HomeKitSnapshot.self, from: data)
    } catch {
      throw .notASnapshot
    }
    return try home(from: snapshot)
  }

  /// The home of `snapshot`. Each id must be a UUID. A room keeps only the
  /// ids of accessories in the snapshot. A zone has each room with a name in
  /// its `roomNames`, and an accessory is in the first room with its
  /// `roomName`, so two rooms with one name open.
  static func home(from snapshot: HomeKitSnapshot) throws(SnapshotError) -> Home {
    let file = snapshot.home
    let accessoryIDs = try Set(
      file.accessories.map { accessory throws(SnapshotError) in
        try uuid(accessory.uniqueIdentifier)
      }
    )
    let rooms = try file.rooms.map { room throws(SnapshotError) in
      Room(
        id: try uuid(room.uniqueIdentifier),
        name: room.name,
        accessoryIDs: try room.accessoryIdentifiers
          .map { id throws(SnapshotError) in try uuid(id) }
          .filter(accessoryIDs.contains)
      )
    }
    return Home(
      id: try uuid(file.uniqueIdentifier),
      name: file.name,
      isPrimary: file.isPrimary,
      currentUserName: file.currentUserName,
      rooms: rooms,
      zones: try file.zones.map { zone throws(SnapshotError) in
        Zone(
          id: try uuid(zone.uniqueIdentifier),
          name: zone.name,
          roomIDs: rooms.filter { zone.roomNames.contains($0.name) }.map(\.id)
        )
      },
      accessories: try file.accessories.map { accessory throws(SnapshotError) in
        try self.accessory(from: accessory, rooms: rooms)
      }
    )
  }

  /// The name of the file of a snapshot of the home named `homeName`, taken
  /// at `date`: `HomeKitSnapshot-<name>-<yyyy-MM-dd-HHmm>.json`, with the
  /// local time. Each run of characters in the name that are not letters or
  /// digits becomes one `-`, and no `-` is at either end.
  ///
  /// The date is Gregorian whatever the device's calendar, as the old app's
  /// `en_US_POSIX` formatter writes it, so only the time zone changes it.
  static func fileName(homeName: String, date: Date, timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd-HHmm"
    let name =
      homeName
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { !$0.isEmpty }
      .joined(separator: "-")
    return "HomeKitSnapshot-\(name)-\(formatter.string(from: date)).json"
  }

  private static func snapshot(
    of accessory: Accessory,
    in home: Home,
    values: [UUID: CharacteristicValue]
  ) -> AccessorySnapshot {
    AccessorySnapshot(
      name: accessory.name,
      uniqueIdentifier: accessory.id.uuidString,
      manufacturer: accessory.manufacturer,
      model: accessory.model,
      firmwareVersion: accessory.firmwareVersion,
      category: accessory.category,
      isReachable: accessory.isReachable,
      isBridged: accessory.isBridged,
      isBlocked: accessory.isBlocked,
      roomName: home.rooms.first { $0.accessoryIDs.contains(accessory.id) }?.name,
      services: accessory.services.map { service in
        ServiceSnapshot(
          name: service.name,
          uniqueIdentifier: service.id.uuidString,
          serviceType: service.serviceType,
          friendlyType: BrowserTree.friendlyType(of: service.serviceType),
          isPrimary: service.isPrimary,
          isUserInteractive: service.isUserInteractive,
          characteristics: service.characteristics.map { snapshot(of: $0, values: values) }
        )
      }
    )
  }

  private static func snapshot(
    of characteristic: Characteristic,
    values: [UUID: CharacteristicValue]
  ) -> CharacteristicSnapshot {
    let metadata = characteristic.metadata
    let properties = characteristic.properties
    return CharacteristicSnapshot(
      localizedDescription: characteristic.localizedDescription,
      uniqueIdentifier: characteristic.id.uuidString,
      characteristicType: characteristic.characteristicType,
      value: (values[characteristic.id] ?? characteristic.value)?.text,
      format: metadata.format,
      units: metadata.units,
      minimumValue: metadata.minimumValue,
      maximumValue: metadata.maximumValue,
      stepValue: metadata.stepValue,
      maxLength: metadata.maxLength,
      manufacturerDescription: metadata.manufacturerDescription,
      properties: [
        properties.isReadable ? "readable" : nil,
        properties.isWritable ? "writable" : nil,
        properties.supportsEventNotification ? "notify" : nil,
        properties.isHidden ? "hidden" : nil,
      ].compactMap { $0 }
    )
  }

  private static func accessory(
    from file: AccessorySnapshot,
    rooms: [Room]
  ) throws(SnapshotError) -> Accessory {
    Accessory(
      id: try uuid(file.uniqueIdentifier),
      name: file.name,
      manufacturer: file.manufacturer,
      model: file.model,
      firmwareVersion: file.firmwareVersion,
      category: file.category,
      isReachable: file.isReachable,
      isBridged: file.isBridged,
      isBlocked: file.isBlocked,
      roomID: file.roomName.flatMap { name in rooms.first { $0.name == name }?.id },
      services: try file.services.map { service throws(SnapshotError) in
        Service(
          id: try uuid(service.uniqueIdentifier),
          name: service.name,
          serviceType: service.serviceType,
          isPrimary: service.isPrimary,
          isUserInteractive: service.isUserInteractive,
          characteristics: try service.characteristics.map { characteristic throws(SnapshotError) in
            try self.characteristic(from: characteristic)
          }
        )
      }
    )
  }

  private static func characteristic(
    from file: CharacteristicSnapshot
  ) throws(SnapshotError) -> Characteristic {
    Characteristic(
      id: try uuid(file.uniqueIdentifier),
      localizedDescription: file.localizedDescription,
      characteristicType: file.characteristicType,
      metadata: CharacteristicMetadata(
        format: file.format,
        units: file.units,
        manufacturerDescription: file.manufacturerDescription,
        minimumValue: file.minimumValue,
        maximumValue: file.maximumValue,
        stepValue: file.stepValue,
        maxLength: file.maxLength
      ),
      properties: CharacteristicProperties(
        isReadable: file.properties.contains("readable"),
        isWritable: file.properties.contains("writable"),
        supportsEventNotification: file.properties.contains("notify"),
        isHidden: file.properties.contains("hidden")
      ),
      value: file.value.map(CharacteristicValue.init(text:))
    )
  }

  private static func uuid(_ text: String) throws(SnapshotError) -> UUID {
    guard let id = UUID(uuidString: text) else { throw .notASnapshot }
    return id
  }
}

extension Array {
  /// In name order, as the old app sorts a snapshot.
  fileprivate func sorted(byName name: (Element) -> String) -> [Element] {
    sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
  }
}
