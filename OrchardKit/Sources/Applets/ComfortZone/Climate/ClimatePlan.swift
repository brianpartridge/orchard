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

/// The writes of a climate configuration, as the old `planWrites` and its
/// builders.
enum ClimatePlan {
  /// The writes that apply `configuration` with `settings` to `accessories`,
  /// grouped by room in the order of the rooms' first accessories, and in
  /// each room in the order of `accessories`. A room with no write is left
  /// out. A configuration that this build does not know writes nothing, and
  /// so does one that uses the fan with a speed that this build does not
  /// know.
  static func writes(
    for configuration: ClimateConfiguration,
    settings: ClimateSettings,
    accessories: [ClimateAccessory]
  ) -> [RoomWrites] {
    guard settings.fanSpeed.isKnown || !configuration.usesFan else { return [] }
    var rooms: [RoomWrites] = []
    for accessory in accessories {
      let writes = writes(for: configuration, settings: settings, accessory: accessory)
      guard !writes.isEmpty else { continue }
      if let index = rooms.firstIndex(where: { $0.roomID == accessory.roomID }) {
        rooms[index].writes += writes
      } else {
        rooms.append(RoomWrites(roomID: accessory.roomID, writes: writes))
      }
    }
    return rooms
  }

  private static func writes(
    for configuration: ClimateConfiguration,
    settings: ClimateSettings,
    accessory: ClimateAccessory
  ) -> [PlannedWrite] {
    let builder = WriteBuilder(accessory: accessory)
    let speed = settings.fanSpeed
    let oscillates = settings.oscillates
    switch ClimateConfiguration(rawValue: configuration.rawValue) {
    case .allOff:
      // Never the fan mode switch: turning the thermostat off turns it off on
      // the device, and a write to it after that can start the unit again.
      return builder.thermostatOff() + builder.fanOff()
    case .fansOnly:
      switch accessory.kind {
      case .radiator:
        return builder.thermostatOff()
      case .heatPump where accessory.fanModeSwitch != nil:
        // The switch turns on the unit's own fan-only mode, which turns the
        // thermostat off, so nothing writes to the thermostat.
        return builder.fanModeSwitchOn() + builder.fanSettings(speed: speed, oscillates: oscillates)
      case .heatPump:
        return builder.thermostatOff() + builder.fanOn(speed: speed, oscillates: oscillates)
      case .fan:
        return builder.fanOn(speed: speed, oscillates: oscillates)
      }
    case .cool:
      switch accessory.kind {
      case .radiator:
        return builder.thermostatOff()
      case .heatPump:
        return builder.thermostatMode(.cool, celsius: settings.primaryTemperature)
          + builder.fanOn(speed: speed, oscillates: oscillates)
      case .fan:
        return []
      }
    case .heatOil:
      switch accessory.kind {
      case .radiator:
        return builder.thermostatMode(.heat, celsius: settings.primaryTemperature)
      case .heatPump:
        return builder.thermostatOff() + builder.fanOff()
      case .fan:
        return builder.fanOff()
      }
    case .heatElectric:
      switch accessory.kind {
      case .radiator:
        return builder.thermostatOff()
      case .heatPump:
        return builder.thermostatMode(.heat, celsius: settings.primaryTemperature)
          + builder.fanOn(speed: speed, oscillates: oscillates)
      case .fan:
        return []
      }
    case .heatBoth:
      switch accessory.kind {
      case .radiator:
        return builder.thermostatMode(.heat, celsius: settings.secondaryTemperature)
      case .heatPump:
        return builder.thermostatMode(.heat, celsius: settings.primaryTemperature)
          + builder.fanOn(speed: speed, oscillates: oscillates)
      case .fan:
        return []
      }
    case .unknown:
      return []
    }
  }
}

/// The writes of one accessory. A characteristic that the accessory lacks is
/// skipped.
private struct WriteBuilder {
  /// Target heating cooling: 1 heats, 2 cools.
  enum ThermostatMode: Int {
    case heat = 1
    case cool = 2
  }

  let accessory: ClimateAccessory

  /// Target heating cooling 0, and nothing else. A write of the target
  /// temperature can start some units again in their last mode.
  func thermostatOff() -> [PlannedWrite] {
    guard let mode = accessory.thermostat?.characteristic(.targetHeatingCooling) else { return [] }
    return [write(mode, .int(0))]
  }

  /// Target heating cooling, then target temperature.
  func thermostatMode(_ mode: ThermostatMode, celsius: Double) -> [PlannedWrite] {
    guard let thermostat = accessory.thermostat else { return [] }
    return [
      thermostat.characteristic(.targetHeatingCooling).map { write($0, .int(mode.rawValue)) },
      thermostat.characteristic(.targetTemperature).map { write($0, .double(celsius)) },
    ]
    .compactMap { $0 }
  }

  /// The switch's power state on.
  func fanModeSwitchOn() -> [PlannedWrite] {
    guard let power = accessory.fanModeSwitch?.characteristic(.powerState) else { return [] }
    return [write(power, .bool(true))]
  }

  /// Target fan state first, 1 for Auto and 0 for manual, so that the power
  /// and the speed take effect. Then, in the service's order: power state,
  /// active, rotation speed unless Auto, and swing mode.
  func fanOn(speed: FanSpeed, oscillates: Bool) -> [PlannedWrite] {
    guard let fan = accessory.fan else { return [] }
    var writes: [PlannedWrite] = []
    if let targetFanState = fan.characteristic(.targetFanState) {
      writes.append(write(targetFanState, .int(speed == .auto ? 1 : 0)))
    }
    for characteristic in fan.characteristics {
      switch characteristic.kind {
      case .powerState: writes.append(write(characteristic, .bool(true)))
      case .active: writes.append(write(characteristic, .int(1)))
      case .rotationSpeed:
        if let percent = speed.rotationSpeedPercent { writes.append(write(characteristic, .double(percent))) }
      case .swingMode: writes.append(write(characteristic, .int(oscillates ? 1 : 0)))
      default: continue
      }
    }
    return writes
  }

  /// Power state off and active 0, in the service's order.
  func fanOff() -> [PlannedWrite] {
    guard let fan = accessory.fan else { return [] }
    return fan.characteristics.compactMap { characteristic in
      switch characteristic.kind {
      case .powerState: write(characteristic, .bool(false))
      case .active: write(characteristic, .int(0))
      default: nil
      }
    }
  }

  /// Rotation speed unless Auto, and swing mode, in the service's order, for
  /// a fan that its fan mode switch turns on.
  func fanSettings(speed: FanSpeed, oscillates: Bool) -> [PlannedWrite] {
    guard let fan = accessory.fan else { return [] }
    return fan.characteristics.compactMap { characteristic in
      switch characteristic.kind {
      case .rotationSpeed: speed.rotationSpeedPercent.map { write(characteristic, .double($0)) }
      case .swingMode: write(characteristic, .int(oscillates ? 1 : 0))
      default: nil
      }
    }
  }

  private func write(_ characteristic: Characteristic, _ value: CharacteristicWrite) -> PlannedWrite {
    PlannedWrite(
      characteristicID: characteristic.id,
      value: value,
      accessoryID: accessory.id,
      accessoryDisplayName: accessory.displayName
    )
  }
}
