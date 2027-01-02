import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

@Suite struct LightsSummaryTests {
  typealias C = InventedHome.CharacteristicID

  @Test func countsTheLightsThatAreOn() throws {
    let summary = LightsSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.downstairs),
      values: [C.pantryLightPower: InventedHome.value(1)]
    )

    #expect(summary.onCount == 2)
    #expect(summary.caption == "of 2 on")
    #expect(summary.onNames.shown == ["Kitchen - Kitchen Light", "Kitchen - Pantry Light"])
    #expect(summary.symbol == "lightbulb.fill")
    #expect(summary.tint == .lightOn)
  }

  @Test func aLightWithNoValueIsOff() throws {
    // The pantry light has no value yet.
    let summary = LightsSummary(zone: try InventedHome.zone(InventedHome.ZoneID.downstairs), values: [:])

    #expect(summary.onCount == 1)
    #expect(summary.total == 2)
    #expect(summary.onNames.shown == ["Kitchen - Kitchen Light"])
  }
}

@Suite struct ValvesSummaryTests {
  @Test func countsTheOpenValves() throws {
    // The drip valve is open, the hose valve closed.
    let summary = ValvesSummary(zone: try InventedHome.zone(InventedHome.ZoneID.garden), values: [:])

    #expect(summary.openCount == 1)
    #expect(summary.caption == "of 2 open")
    #expect(summary.openNames.shown == ["Shed - Drip Valve"])
    #expect(summary.symbol == "spigot.fill")
    #expect(summary.tint == .valveOpen)
  }
}

@Suite struct LocksSummaryTests {
  typealias C = InventedHome.CharacteristicID

  @Test func countsTheUnlockedLocks() throws {
    // The front door is locked, the side gate unlocked.
    let summary = LocksSummary(zone: try InventedHome.zone(InventedHome.ZoneID.entry), values: [:])

    #expect(summary.unlockedCount == 1)
    #expect(summary.caption == "of 2 unlocked")
    #expect(summary.unlockedNames.shown == ["Porch - Side Gate Lock"])
    #expect(summary.warning == nil)
    #expect(summary.symbol == "lock.open.fill")
    #expect(summary.tint == .unlocked)
  }

  @Test func aJammedLockWarns() throws {
    let summary = LocksSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.entry),
      values: [C.frontDoorLockState: InventedHome.value(2)]
    )

    #expect(summary.jammedCount == 1)
    #expect(summary.unlockedCount == 1)
    #expect(summary.warning == "1 jammed")
    #expect(summary.symbol == "lock.trianglebadge.exclamationmark")
    #expect(summary.tint == .warning)
  }

  @Test func anUnknownStateCountsAsUnlocked() throws {
    // 3 is unknown.
    let summary = LocksSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.entry),
      values: [C.frontDoorLockState: InventedHome.value(3)]
    )

    #expect(summary.unlockedCount == 2)
    #expect(summary.unlockedNames.shown == ["Porch - Front Door Lock", "Porch - Side Gate Lock"])
  }

  @Test func allLockedSaysSo() throws {
    let summary = LocksSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.entry),
      values: [C.sideGateLockState: InventedHome.value(1)]
    )

    #expect(summary.unlockedCount == 0)
    #expect(summary.caption == "all locked")
    #expect(summary.symbol == "lock.fill")
    #expect(summary.tint == .locked)
  }
}
