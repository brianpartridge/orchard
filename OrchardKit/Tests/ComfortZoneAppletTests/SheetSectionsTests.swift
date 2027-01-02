import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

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
