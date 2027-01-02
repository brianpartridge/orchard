import Foundation
import HomeKitClient

/// A zone of the home as the dashboard shows it: its rooms, their
/// accessories, and its cards.
struct DashboardZone: Equatable, Identifiable, Sendable {
  var id: UUID
  var name: String
  /// The zone's rooms, in HomeKit's order.
  var rooms: [DashboardRoom]
  /// A card for each kind that the zone has, in the order of ``CardKind``.
  var cards: [ZoneCard]

  /// Every accessory of the zone, room by room, in HomeKit's order.
  var accessories: [DashboardAccessory] {
    rooms.flatMap(\.accessories)
  }
}

/// A room of a zone.
struct DashboardRoom: Equatable, Identifiable, Sendable {
  var id: UUID
  var name: String
  /// The room's accessories, in HomeKit's order.
  var accessories: [DashboardAccessory]
}

/// An accessory in a room of a zone.
struct DashboardAccessory: Equatable, Identifiable, Sendable {
  var id: UUID
  var name: String
  /// "<room> - <accessory>", as the old app showed it.
  var displayName: String
  var services: [Service]

  init(_ accessory: Accessory, in room: Room) {
    id = accessory.id
    name = accessory.name
    displayName = Self.displayName(room: room.name, accessory: accessory.name)
    services = accessory.services
  }

  /// "<room> - <accessory>", as the old app showed it.
  static func displayName(room: String, accessory: String) -> String {
    String(
      localized: "\(room) - \(accessory)",
      bundle: .module,
      comment:
        "Comfort Zone: the name of an accessory on a card and in a sheet. The first value is the room, the second the accessory."
    )
  }
}

/// The kinds of card, in the order that a zone shows them.
enum CardKind: CaseIterable, Equatable, Sendable {
  case climate
  case lights
  case valves
  case locks

  /// The name of the card, in the title of its sheet.
  var title: String {
    switch self {
    case .climate:
      String(localized: "Climate", bundle: .module, comment: "Comfort Zone: the name of the climate card.")
    case .lights:
      String(localized: "Lights", bundle: .module, comment: "Comfort Zone: the name of the lights card.")
    case .valves:
      String(localized: "Valves", bundle: .module, comment: "Comfort Zone: the name of the valves card.")
    case .locks:
      String(localized: "Locks", bundle: .module, comment: "Comfort Zone: the name of the locks card.")
    }
  }
}

/// A card of a zone.
struct ZoneCard: Equatable, Sendable {
  var kind: CardKind
  /// The characteristics whose values the card shows. The dashboard watches
  /// them while the card is on screen.
  var watchedIDs: [UUID]
}

enum DashboardZones {
  /// The zones of `home` that have a card, in HomeKit's order.
  ///
  /// A zone's rooms are its `roomIDs` that `home.rooms` has, and a room's
  /// accessories are its `accessoryIDs` that `home.accessories` has, each in
  /// HomeKit's order. A missing id is left out.
  static func zones(in home: Home) -> [DashboardZone] {
    let rooms = Dictionary(home.rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let accessories = Dictionary(
      home.accessories.map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    return home.zones.compactMap { zone in
      var dashboardZone = DashboardZone(
        id: zone.id,
        name: zone.name,
        rooms: zone.roomIDs.compactMap { rooms[$0] }.map { room in
          DashboardRoom(
            id: room.id,
            name: room.name,
            accessories: room.accessoryIDs.compactMap { accessories[$0] }.map {
              DashboardAccessory($0, in: room)
            }
          )
        },
        cards: []
      )
      dashboardZone.cards = CardKind.allCases.compactMap(dashboardZone.card)
      return dashboardZone.cards.isEmpty ? nil : dashboardZone
    }
  }
}

extension DashboardZone {
  /// The card of `kind`, when the zone has one.
  fileprivate func card(_ kind: CardKind) -> ZoneCard? {
    switch kind {
    case .climate:
      let thermostats = thermostatServices
      let fans = fanServices
      guard !thermostats.isEmpty || !fans.isEmpty else { return nil }
      let thermostatIDs = thermostats.flatMap { service in
        [
          service.characteristic(.currentTemperature),
          service.characteristic(.currentHeatingCooling),
          service.characteristic(.targetTemperature),
          service.characteristic(.targetHeatingCooling),
        ]
        .compactMap { $0?.id }
      }
      let fanIDs = fans.flatMap { service in
        service.characteristics
          .filter { $0.kind == .powerState || $0.kind == .active || $0.kind == .currentFanState }
          .map(\.id)
      }
      return ZoneCard(kind: .climate, watchedIDs: thermostatIDs + fanIDs)
    case .lights:
      return deviceCard(.lights, devices: lights)
    case .valves:
      return deviceCard(.valves, devices: valves)
    case .locks:
      return deviceCard(.locks, devices: locks)
    }
  }

  private func deviceCard(_ kind: CardKind, devices: [ZoneDevice]) -> ZoneCard? {
    devices.isEmpty ? nil : ZoneCard(kind: kind, watchedIDs: devices.map(\.characteristic.id))
  }

  /// The thermostat services of the zone, accessory by accessory.
  var thermostatServices: [Service] {
    accessories.flatMap(\.services).filter { $0.kind == .thermostat }
  }

  /// The fan and ventilation fan services of the zone, accessory by accessory.
  var fanServices: [Service] {
    accessories.flatMap(\.services).filter(\.isFan)
  }

  /// Each lightbulb service with a power state.
  var lights: [ZoneDevice] {
    devices(.lightbulb, .powerState)
  }

  /// Each valve service with active.
  var valves: [ZoneDevice] {
    devices(.valve, .active)
  }

  /// Each lock mechanism service with a current lock state.
  var locks: [ZoneDevice] {
    devices(.lockMechanism, .currentLockMechanismState)
  }

  private func devices(_ serviceKind: ServiceKind, _ characteristicKind: CharacteristicKind) -> [ZoneDevice] {
    accessories.flatMap { accessory in
      accessory.services
        .filter { $0.kind == serviceKind }
        .compactMap { $0.characteristic(characteristicKind) }
        .map { ZoneDevice(accessory: accessory, characteristic: $0) }
    }
  }
}

/// A light, valve or lock of a zone: an accessory's service, by the one
/// characteristic that its card reads.
struct ZoneDevice: Equatable, Sendable {
  var accessory: DashboardAccessory
  var characteristic: Characteristic
}
