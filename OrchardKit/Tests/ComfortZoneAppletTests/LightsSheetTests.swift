import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import Testing

@testable import ComfortZoneApplet

/// The lights sheet, which Configure opens over the lights card's sheet. The
/// rules are *Lights* in `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct LightsSheetTests {
  typealias A = InventedHome.AccessoryID
  typealias C = InventedHome.CharacteristicID
  typealias R = InventedHome.RoomID
  typealias ZoneID = InventedHome.ZoneID

  let keyValueStore = comfortZoneKeyValueStore()

  func makeStore(_ state: DashboardFeature.State) -> TestStoreOf<DashboardFeature> {
    TestStore(initialState: state) {
      DashboardFeature()
    } withDependencies: { [keyValueStore] in
      $0.keyValueStore = keyValueStore
    }
  }

  /// A dashboard of Willow House with the sheet of `kind` of the zone `id` open.
  func stateWithCardSheet(_ kind: CardKind, of id: UUID) throws -> DashboardFeature.State {
    var state = DashboardFeature.State(home: InventedHome.home(), expandedZoneIDs: [id])
    state.destination = .cardSheet(
      CardSheetFeature.State(kind: kind, zone: try InventedHome.zone(id), values: [:])
    )
    return state
  }

  /// A dashboard of Willow House with the lights sheet of Downstairs open
  /// over its card's sheet.
  func stateWithLightsSheet() throws -> DashboardFeature.State {
    var state = try stateWithCardSheet(.lights, of: ZoneID.downstairs)
    let zone = try InventedHome.zone(ZoneID.downstairs)
    state.destination?.modify(\.cardSheet) {
      $0.destination = .lights(LightsSheetFeature.State(zone: zone, isApplying: false))
    }
    return state
  }

  /// `action` for the lights sheet over the card's sheet.
  func lights(_ action: LightsSheetFeature.Action.View) -> DashboardFeature.Action {
    .destination(.presented(.cardSheet(.destination(.presented(.lights(.view(action)))))))
  }

  /// The lights sheet of `state`.
  func lightsSheet(in state: DashboardFeature.State) throws -> LightsSheetFeature.State {
    guard case .cardSheet(let cardSheet) = state.destination, case .lights(let sheet) = cardSheet.destination
    else {
      throw SheetMissing()
    }
    return sheet
  }

  struct SheetMissing: Error {}

  @Test
  func opensOnOnAtHalf() async throws {
    let store = makeStore(try stateWithCardSheet(.lights, of: ZoneID.downstairs))
    let zone = try InventedHome.zone(ZoneID.downstairs)

    await store.send(.destination(.presented(.cardSheet(.view(.configureButtonTapped))))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination = .lights(LightsSheetFeature.State(zone: zone, isApplying: false))
      }
    }

    let sheet = try lightsSheet(in: store.state)
    #expect(sheet.mode == .on)
    #expect(sheet.brightnessPercent == 50)
    #expect(sheet.title == "Lights · Downstairs")
    #expect(sheet.lights.map(\.displayName) == ["Kitchen - Kitchen Light", "Kitchen - Pantry Light"])
    #expect(sheet.lights.map(\.canDim) == [true, false])
  }

  @Test
  func onlyTheLightsCardHasConfigure() async throws {
    let store = makeStore(try stateWithCardSheet(.valves, of: ZoneID.garden))

    // A `destination` of the card's sheet would fail the exhaustive store.
    await store.send(.destination(.presented(.cardSheet(.view(.configureButtonTapped)))))

    guard case .cardSheet(let sheet) = store.state.destination else {
      Issue.record("No sheet")
      return
    }
    #expect(!sheet.showsConfigure)
  }

  @Test
  func theSliderShowsOnlyForDimWithADimmableLight() async throws {
    let store = makeStore(try stateWithLightsSheet())
    #expect(try !lightsSheet(in: store.state).showsBrightness)

    await store.send(lights(.modeTapped(.dim))) {
      $0.destination?.modify(\.cardSheet) { $0.destination?.modify(\.lights) { $0.mode = .dim } }
    }
    #expect(try lightsSheet(in: store.state).showsBrightness)

    await store.send(lights(.modeTapped(.off))) {
      $0.destination?.modify(\.cardSheet) { $0.destination?.modify(\.lights) { $0.mode = .off } }
    }
    #expect(try !lightsSheet(in: store.state).showsBrightness)

    // A zone whose only light has no brightness.
    let lamp = ClimateTestZones.accessory(70, "Lamp", .lightbulb, [.powerState])
    var sheet = LightsSheetFeature.State(
      zone: try ClimateTestZones.zone([("Annex", [lamp])]),
      isApplying: false
    )
    sheet.mode = .dim
    #expect(!sheet.showsBrightness)
  }

  @Test
  func theBrightnessStaysFromOneToOneHundred() async throws {
    let store = makeStore(try stateWithLightsSheet())

    await store.send(lights(.brightnessChanged(0))) {
      $0.destination?.modify(\.cardSheet) { $0.destination?.modify(\.lights) { $0.brightness = 1 } }
    }
    await store.send(lights(.brightnessChanged(140))) {
      $0.destination?.modify(\.cardSheet) { $0.destination?.modify(\.lights) { $0.brightness = 100 } }
    }
  }

  @Test
  func applyHandsTheWritesToTheRoot() async throws {
    let store = makeStore(try stateWithLightsSheet())
    await store.send(lights(.modeTapped(.dim))) {
      $0.destination?.modify(\.cardSheet) { $0.destination?.modify(\.lights) { $0.mode = .dim } }
    }
    await store.send(lights(.brightnessChanged(30))) {
      $0.destination?.modify(\.cardSheet) { $0.destination?.modify(\.lights) { $0.brightness = 30 } }
    }
    let rooms = [
      RoomWrites(
        roomID: R.kitchen,
        writes: [
          PlannedWrite(
            characteristicID: C.kitchenLightPower,
            value: .bool(true),
            accessoryID: A.kitchenLight,
            accessoryDisplayName: "Kitchen - Kitchen Light"
          ),
          PlannedWrite(
            characteristicID: C.kitchenLightBrightness,
            value: .int(30),
            accessoryID: A.kitchenLight,
            accessoryDisplayName: "Kitchen - Kitchen Light"
          ),
          PlannedWrite(
            characteristicID: C.pantryLightPower,
            value: .bool(true),
            accessoryID: A.pantryLight,
            accessoryDisplayName: "Kitchen - Pantry Light"
          ),
        ]
      )
    ]

    await store.send(lights(.applyButtonTapped))

    await store.receive(\.destination.cardSheet.destination.lights.delegate)
    // Apply closes both sheets.
    await store.receive(\.destination.cardSheet.delegate) {
      $0.destination = nil
    }
    await store.receive(\.delegate, .apply(zoneID: ZoneID.downstairs, rooms: rooms))
  }

  @Test
  func cancelClosesOnlyTheLightsSheet() async throws {
    let store = makeStore(try stateWithLightsSheet())

    await store.send(lights(.cancelButtonTapped))

    await store.receive(\.destination.cardSheet.destination.dismiss) {
      $0.destination?.modify(\.cardSheet) { $0.destination = nil }
    }
  }

  @Test
  func noLightTurnsApplyOff() async throws {
    let garden = try InventedHome.zone(ZoneID.garden)
    let store = TestStore(initialState: LightsSheetFeature.State(zone: garden, isApplying: false)) {
      LightsSheetFeature()
    }
    #expect(store.state.lights.isEmpty)
    #expect(!store.state.canApply)

    // A delegate action would fail the exhaustive store.
    await store.send(.view(.applyButtonTapped))
  }
}
