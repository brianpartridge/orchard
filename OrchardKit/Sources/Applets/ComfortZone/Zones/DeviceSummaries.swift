import Foundation
import HomeKitClient

/// What the lights card of a zone shows: "<x>", "of <n> on", and the lights
/// that are on. A light with no value yet is off.
struct LightsSummary: Equatable, Sendable {
  var onCount: Int
  var total: Int
  var onNames: CardNames

  init(zone: DashboardZone, values: CharacteristicValues) {
    let lights = zone.lights
    let on = lights.filter { $0.characteristic.bool(in: values) == true }
    onCount = on.count
    total = lights.count
    onNames = CardNames(on.map(\.accessory.displayName))
  }

  var caption: String {
    String(
      localized: "of \(total) on",
      bundle: .module,
      comment:
        "Comfort Zone: on the lights card, under the number of lights that are on. The value is the number of lights in the zone."
    )
  }

  var symbol: String {
    onCount > 0 ? "lightbulb.fill" : "lightbulb"
  }

  var tint: ZoneTint {
    onCount > 0 ? .lightOn : .inactive
  }
}

/// What the valves card of a zone shows: "<x>", "of <n> open", and the
/// valves that are open. A valve with no value yet is closed.
struct ValvesSummary: Equatable, Sendable {
  var openCount: Int
  var total: Int
  var openNames: CardNames

  init(zone: DashboardZone, values: CharacteristicValues) {
    let valves = zone.valves
    let open = valves.filter { $0.characteristic.bool(in: values) == true }
    openCount = open.count
    total = valves.count
    openNames = CardNames(open.map(\.accessory.displayName))
  }

  var caption: String {
    String(
      localized: "of \(total) open",
      bundle: .module,
      comment:
        "Comfort Zone: on the valves card, under the number of valves that are open. The value is the number of valves in the zone."
    )
  }

  var symbol: String {
    openCount > 0 ? "spigot.fill" : "spigot"
  }

  var tint: ZoneTint {
    openCount > 0 ? .valveOpen : .inactive
  }
}

/// The state of a lock, from its current lock state.
enum LockState: Equatable, Sendable {
  case locked
  case jammed
  /// Unsecured, unknown, or no value yet.
  case unlocked

  init(_ device: ZoneDevice, values: CharacteristicValues) {
    switch device.characteristic.int(in: values) {
    case 1: self = .locked
    case 2: self = .jammed
    default: self = .unlocked
    }
  }
}

/// What the locks card of a zone shows: "<x>", "of <n> unlocked" or "all
/// locked", the locks that are unlocked, and "<j> jammed".
struct LocksSummary: Equatable, Sendable {
  var unlockedCount: Int
  var jammedCount: Int
  var total: Int
  var unlockedNames: CardNames

  init(zone: DashboardZone, values: CharacteristicValues) {
    let locks = zone.locks
    let unlocked = locks.filter { LockState($0, values: values) == .unlocked }
    unlockedCount = unlocked.count
    jammedCount = locks.filter { LockState($0, values: values) == .jammed }.count
    total = locks.count
    unlockedNames = CardNames(unlocked.map(\.accessory.displayName))
  }

  var caption: String {
    guard unlockedCount > 0 else {
      return String(
        localized: "all locked",
        bundle: .module,
        comment: "Comfort Zone: on the locks card, under the number 0, when no lock of the zone is unlocked."
      )
    }
    return String(
      localized: "of \(total) unlocked",
      bundle: .module,
      comment:
        "Comfort Zone: on the locks card, under the number of locks that are unlocked. The value is the number of locks in the zone."
    )
  }

  /// "<j> jammed", when a lock is jammed.
  var warning: String? {
    guard jammedCount > 0 else { return nil }
    return String(
      localized: "\(jammedCount) jammed",
      bundle: .module,
      comment: "Comfort Zone: the warning on the locks card. The value is the number of jammed locks."
    )
  }

  var symbol: String {
    if jammedCount > 0 { return "lock.trianglebadge.exclamationmark" }
    return unlockedCount > 0 ? "lock.open.fill" : "lock.fill"
  }

  var tint: ZoneTint {
    if jammedCount > 0 { return .warning }
    return unlockedCount > 0 ? .unlocked : .locked
  }
}
