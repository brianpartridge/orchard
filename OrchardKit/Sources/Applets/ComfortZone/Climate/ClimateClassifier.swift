import Foundation
import HomeKitClient

/// A radiator, a heat pump or a fan alone of a zone, as the old
/// `ClimateAccessoryInfo`.
struct ClimateAccessory: Equatable, Identifiable, Sendable {
  enum Kind: Equatable, Sendable {
    /// A thermostat with no fan.
    case radiator
    /// A thermostat and a fan: on one accessory, or on two that share a name.
    case heatPump
    /// A fan with no thermostat.
    case fan
  }

  /// The accessory's id. For a heat pump of two accessories, the thermostat's.
  var id: UUID
  var roomID: UUID
  var kind: Kind
  /// "<room> - <accessory>". For a heat pump of two accessories, the start
  /// of the name that both share stands for the accessory.
  var displayName: String
  var thermostat: Service?
  var fan: Service?
  /// A switch of the room that turns on the heat pump's own fan-only mode.
  /// Turning the thermostat on turns it off on the device.
  var fanModeSwitch: Service?
}

enum ClimateClassifier {
  /// The climate accessories of `zone`, room by room, in the order of the old
  /// `ClimateAccessoryClassifier.classify`: in each room, the heat pumps on one
  /// accessory, then each thermostat alone as a heat pump or a radiator, then
  /// the fans alone.
  static func accessories(in zone: DashboardZone) -> [ClimateAccessory] {
    zone.rooms.flatMap(accessories(in:))
  }

  /// Whether a fan of `accessories` has a swing mode, so the zone offers
  /// oscillation.
  static func oscillates(_ accessories: [ClimateAccessory]) -> Bool {
    accessories.contains { $0.fan?.characteristic(.swingMode) != nil }
  }

  private static func accessories(in room: DashboardRoom) -> [ClimateAccessory] {
    var combined: [(DashboardAccessory, thermostat: Service, fan: Service)] = []
    var thermostatsAlone: [(DashboardAccessory, Service)] = []
    var fansAlone: [(DashboardAccessory, Service)] = []
    var switches: [(DashboardAccessory, Service)] = []

    for accessory in room.accessories {
      let thermostat = accessory.services.first { $0.kind == .thermostat }
      let fan = accessory.services.first(where: \.isFan)
      let `switch` = accessory.services.first { $0.kind == .switch }
      switch (thermostat, fan, `switch`) {
      case (.some(let thermostat), .some(let fan), _): combined.append((accessory, thermostat, fan))
      case (.some(let thermostat), .none, _): thermostatsAlone.append((accessory, thermostat))
      case (.none, .some(let fan), _): fansAlone.append((accessory, fan))
      case (.none, .none, .some(let `switch`)): switches.append((accessory, `switch`))
      case (.none, .none, .none): continue
      }
    }

    var result: [ClimateAccessory] = []
    for (accessory, thermostat, fan) in combined {
      result.append(
        ClimateAccessory(
          id: accessory.id,
          roomID: room.id,
          kind: .heatPump,
          displayName: accessory.displayName,
          thermostat: thermostat,
          fan: fan,
          fanModeSwitch: takeFanModeSwitch(matching: [accessory.name], from: &switches)
        )
      )
    }

    for (thermostatAccessory, thermostat) in thermostatsAlone {
      if let index = pairIndex(for: thermostatAccessory.name, in: fansAlone) {
        let (fanAccessory, fan) = fansAlone.remove(at: index)
        // A pair shares at least 3 characters, so the shared name is never empty.
        let sharedName = sharedBaseName(thermostatAccessory.name, fanAccessory.name)
        result.append(
          ClimateAccessory(
            id: thermostatAccessory.id,
            roomID: room.id,
            kind: .heatPump,
            displayName: DashboardAccessory.displayName(room: room.name, accessory: sharedName),
            thermostat: thermostat,
            fan: fan,
            fanModeSwitch: takeFanModeSwitch(
              matching: [thermostatAccessory.name, fanAccessory.name],
              from: &switches
            )
          )
        )
      } else {
        result.append(
          ClimateAccessory(
            id: thermostatAccessory.id,
            roomID: room.id,
            kind: .radiator,
            displayName: thermostatAccessory.displayName,
            thermostat: thermostat,
            fan: nil,
            fanModeSwitch: nil
          )
        )
      }
    }

    for (fanAccessory, fan) in fansAlone {
      result.append(
        ClimateAccessory(
          id: fanAccessory.id,
          roomID: room.id,
          kind: .fan,
          displayName: fanAccessory.displayName,
          thermostat: nil,
          fan: fan,
          fanModeSwitch: nil
        )
      )
    }
    return result
  }

  /// Takes the switch of a heat pump from `switches`: the one whose name
  /// shares the longest start of at least 3 characters with one of `names`,
  /// else the first one whose name has "fan mode", "fanmode" or "fan only".
  private static func takeFanModeSwitch(
    matching names: [String],
    from switches: inout [(DashboardAccessory, Service)]
  ) -> Service? {
    var bestPrefixIndex: Int?
    var bestPrefixLength = 0
    var keywordIndex: Int?
    for (index, (accessory, _)) in switches.enumerated() {
      let prefixLength = names.map { sharedBaseName($0, accessory.name).count }.max() ?? 0
      if prefixLength >= 3 && prefixLength > bestPrefixLength {
        bestPrefixLength = prefixLength
        bestPrefixIndex = index
      }
      let lowercased = accessory.name.lowercased()
      if keywordIndex == nil,
        lowercased.contains("fan mode") || lowercased.contains("fanmode") || lowercased.contains("fan only")
      {
        keywordIndex = index
      }
    }
    guard let index = bestPrefixIndex ?? keywordIndex else { return nil }
    return switches.remove(at: index).1
  }

  /// The fan alone whose name shares the longest start with `name`, of at
  /// least 3 characters, so that names that share little stay apart.
  private static func pairIndex(for name: String, in fans: [(DashboardAccessory, Service)]) -> Int? {
    var bestIndex: Int?
    var bestPrefixLength = 0
    for (index, (fanAccessory, _)) in fans.enumerated() {
      let prefixLength = sharedBaseName(name, fanAccessory.name).count
      if prefixLength >= 3 && prefixLength > bestPrefixLength {
        bestPrefixLength = prefixLength
        bestIndex = index
      }
    }
    return bestIndex
  }

  /// The start that `a` and `b` share, ignoring case, with spaces and
  /// punctuation trimmed from both ends, in `a`'s letters.
  static func sharedBaseName(_ a: String, _ b: String) -> String {
    var indexA = a.startIndex
    var indexB = b.startIndex
    while indexA < a.endIndex, indexB < b.endIndex, a[indexA].lowercased() == b[indexB].lowercased() {
      indexA = a.index(after: indexA)
      indexB = b.index(after: indexB)
    }
    return String(a[a.startIndex..<indexA])
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: .punctuationCharacters)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
