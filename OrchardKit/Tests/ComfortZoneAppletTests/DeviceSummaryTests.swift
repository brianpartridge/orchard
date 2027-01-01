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

@Suite struct SheetSectionsTests {
  typealias A = InventedHome.AccessoryID
  typealias C = InventedHome.CharacteristicID

  @Test func climateSplitsActiveAndIdle() throws {
    let sections = SheetSections.sections(
      of: .climate,
      in: try InventedHome.zone(InventedHome.ZoneID.downstairs),
      values: [
        C.loungeCurrentHeatingCooling: InventedHome.value(1),
        C.loungeActive: InventedHome.value(1),
        C.hallFanPower: InventedHome.value(1),
      ]
    )

    #expect(
      sections == [
        SheetSection(
          kind: .active,
          rows: [
            SheetRow(
              id: A.hallMiniSplitFan,
              displayName: "Hall - Hall Mini Split Fan",
              symbol: "fan.fill",
              tint: .fans,
              detail: "Fan on"
            ),
            SheetRow(
              id: A.loungeHeatPump,
              displayName: "Lounge - Lounge Heat Pump",
              symbol: "flame.fill",
              tint: .heating,
              detail: "Heating · Fan on"
            ),
          ]
        ),
        SheetSection(
          kind: .idle,
          rows: [
            SheetRow(
              id: A.hallMiniSplit,
              displayName: "Hall - Hall Mini Split",
              symbol: "thermometer.medium",
              tint: .inactive,
              detail: nil
            ),
            SheetRow(
              id: A.kitchenRadiator,
              displayName: "Kitchen - Kitchen Radiator",
              symbol: "thermometer.medium",
              tint: .inactive,
              detail: nil
            ),
          ]
        ),
      ]
    )
  }

  @Test func everyLockIsInASection() throws {
    // The front door's state is unknown, and the side gate is jammed.
    let sections = SheetSections.sections(
      of: .locks,
      in: try InventedHome.zone(InventedHome.ZoneID.entry),
      values: [
        C.frontDoorLockState: InventedHome.value(3),
        C.sideGateLockState: InventedHome.value(2),
      ]
    )

    #expect(
      sections == [
        SheetSection(
          kind: .jammed,
          rows: [
            SheetRow(
              id: C.sideGateLockState,
              displayName: "Porch - Side Gate Lock",
              symbol: "lock.trianglebadge.exclamationmark",
              tint: .warning,
              detail: nil
            )
          ]
        ),
        SheetSection(
          kind: .unlocked,
          rows: [
            SheetRow(
              id: C.frontDoorLockState,
              displayName: "Porch - Front Door Lock",
              symbol: "lock.open.fill",
              tint: .unlocked,
              detail: nil
            )
          ]
        ),
      ]
    )
  }
}
