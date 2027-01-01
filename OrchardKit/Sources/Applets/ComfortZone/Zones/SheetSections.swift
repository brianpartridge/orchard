import Foundation
import HomeKitClient

/// A section of a card's sheet.
struct SheetSection: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case active
    case idle
    case on
    case off
    case open
    case closed
    case jammed
    case unlocked
    case locked

    var title: String {
      switch self {
      case .active:
        String(
          localized: "Active",
          bundle: .module,
          comment: "Comfort Zone: the sheet section of climate accessories that heat, cool or run a fan."
        )
      case .idle:
        String(
          localized: "Idle",
          bundle: .module,
          comment:
            "Comfort Zone: the climate of a zone where nothing runs and nothing is set, and the sheet section of climate accessories that are off."
        )
      case .on:
        String(
          localized: "On",
          bundle: .module,
          comment: "Comfort Zone: the sheet section of lights that are on."
        )
      case .off:
        String(
          localized: "Off",
          bundle: .module,
          comment: "Comfort Zone: the sheet section of lights that are off."
        )
      case .open:
        String(
          localized: "Open",
          bundle: .module,
          comment: "Comfort Zone: the sheet section of valves that are open."
        )
      case .closed:
        String(
          localized: "Closed",
          bundle: .module,
          comment: "Comfort Zone: the sheet section of valves that are closed."
        )
      case .jammed:
        String(
          localized: "Jammed",
          bundle: .module,
          comment: "Comfort Zone: the sheet section of locks that are jammed."
        )
      case .unlocked:
        String(
          localized: "Unlocked",
          bundle: .module,
          comment: "Comfort Zone: the sheet section of locks that are unlocked, or whose state is not known."
        )
      case .locked:
        String(
          localized: "Locked",
          bundle: .module,
          comment: "Comfort Zone: the sheet section of locks that are locked."
        )
      }
    }
  }

  var kind: Kind
  /// The accessories of the section, in name order.
  var rows: [SheetRow]
}

/// An accessory in a sheet.
struct SheetRow: Equatable, Identifiable, Sendable {
  /// The accessory's id for climate, else the id of the characteristic
  /// that the card reads.
  var id: UUID
  var displayName: String
  /// The SF Symbol of the row.
  var symbol: String
  var tint: ZoneTint
  /// What a climate accessory does, such as "Heating · Fan on".
  var detail: String?
}

enum SheetSections {
  /// The sections of the sheet of `card`, in their order. Every accessory of
  /// the card's kind is in one of them. A section with no accessory is left out.
  static func sections(of card: CardKind, in zone: DashboardZone, values: CharacteristicValues)
    -> [SheetSection]
  {
    let sections: [SheetSection] =
      switch card {
      case .climate: climate(zone, values: values)
      case .lights: lights(zone, values: values)
      case .valves: valves(zone, values: values)
      case .locks: locks(zone, values: values)
      }
    return sections.filter { !$0.rows.isEmpty }
  }

  private static func climate(_ zone: DashboardZone, values: CharacteristicValues) -> [SheetSection] {
    let statuses = zone.accessories
      .compactMap { ClimateStatus($0, values: values) }
      .sortedByName(\.accessory.displayName, id: \.accessory.id)
    return [
      SheetSection(kind: .active, rows: statuses.filter(\.isOn).map(\.row)),
      SheetSection(kind: .idle, rows: statuses.filter { !$0.isOn }.map(\.row)),
    ]
  }

  private static func lights(_ zone: DashboardZone, values: CharacteristicValues) -> [SheetSection] {
    let lights = zone.lights.sortedByName(\.accessory.displayName, id: \.characteristic.id)
    let isOn = { (light: ZoneDevice) in light.characteristic.bool(in: values) == true }
    return [
      SheetSection(
        kind: .on,
        rows: lights.filter(isOn).map { row($0, symbol: "lightbulb.fill", tint: .lightOn) }
      ),
      SheetSection(
        kind: .off,
        rows: lights.filter { !isOn($0) }.map { row($0, symbol: "lightbulb", tint: .inactive) }
      ),
    ]
  }

  private static func valves(_ zone: DashboardZone, values: CharacteristicValues) -> [SheetSection] {
    let valves = zone.valves.sortedByName(\.accessory.displayName, id: \.characteristic.id)
    let isOpen = { (valve: ZoneDevice) in valve.characteristic.bool(in: values) == true }
    return [
      SheetSection(
        kind: .open,
        rows: valves.filter(isOpen).map { row($0, symbol: "spigot.fill", tint: .valveOpen) }
      ),
      SheetSection(
        kind: .closed,
        rows: valves.filter { !isOpen($0) }.map { row($0, symbol: "spigot", tint: .inactive) }
      ),
    ]
  }

  private static func locks(_ zone: DashboardZone, values: CharacteristicValues) -> [SheetSection] {
    let locks = zone.locks.sortedByName(\.accessory.displayName, id: \.characteristic.id)
    let inState = { (state: LockState) in locks.filter { LockState($0, values: values) == state } }
    return [
      SheetSection(
        kind: .jammed,
        rows: inState(.jammed).map { row($0, symbol: "lock.trianglebadge.exclamationmark", tint: .warning) }
      ),
      SheetSection(
        kind: .unlocked,
        rows: inState(.unlocked).map { row($0, symbol: "lock.open.fill", tint: .unlocked) }
      ),
      SheetSection(kind: .locked, rows: inState(.locked).map { row($0, symbol: "lock.fill", tint: .locked) }),
    ]
  }

  private static func row(_ device: ZoneDevice, symbol: String, tint: ZoneTint) -> SheetRow {
    SheetRow(
      id: device.characteristic.id,
      displayName: device.accessory.displayName,
      symbol: symbol,
      tint: tint,
      detail: nil
    )
  }
}

/// What a climate accessory does, as the old `ClimateAccessoryStatus`.
private struct ClimateStatus {
  var accessory: DashboardAccessory
  var hasThermostat: Bool
  var isHeating: Bool
  var isCooling: Bool
  var fanIsOn: Bool

  /// `nil` for an accessory with no thermostat and no fan.
  init?(_ accessory: DashboardAccessory, values: CharacteristicValues) {
    let thermostats = accessory.services.filter { $0.kind == .thermostat }
    let fans = accessory.services.filter(\.isFan)
    guard !thermostats.isEmpty || !fans.isEmpty else { return nil }
    let modes = thermostats.compactMap { $0.characteristic(.currentHeatingCooling)?.int(in: values) }
    self.accessory = accessory
    hasThermostat = !thermostats.isEmpty
    isHeating = modes.contains(1)
    isCooling = modes.contains(2)
    fanIsOn = fans.contains { $0.fanIsOn(in: values) == true }
  }

  var isOn: Bool {
    isHeating || isCooling || fanIsOn
  }

  var row: SheetRow {
    SheetRow(id: accessory.id, displayName: accessory.displayName, symbol: symbol, tint: tint, detail: detail)
  }

  private var symbol: String {
    if isHeating { return "flame.fill" }
    if isCooling { return "snowflake" }
    if fanIsOn { return "fan.fill" }
    return hasThermostat ? "thermometer.medium" : "fan"
  }

  private var tint: ZoneTint {
    if isHeating { return .heating }
    if isCooling { return .cooling }
    if fanIsOn { return .fans }
    return .inactive
  }

  private var detail: String? {
    var parts: [String] = []
    if isHeating { parts.append(ClimateMode.heating.label) }
    if isCooling { parts.append(ClimateMode.cooling.label) }
    if fanIsOn {
      parts.append(
        String(
          localized: "Fan on",
          bundle: .module,
          comment: "Comfort Zone: in the climate sheet, under an accessory whose fan runs."
        )
      )
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }
}
