import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import Testing

@testable import ComfortZoneApplet

/// The climate sheet, which Configure opens over the climate card's sheet.
/// The rules are *The sheet* and *Configurations* in
/// `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct ClimateSheetTests {
  typealias A = InventedHome.AccessoryID
  typealias C = InventedHome.CharacteristicID
  typealias R = InventedHome.RoomID
  typealias Z = ClimateTestZones
  typealias ZoneID = InventedHome.ZoneID

  /// A locale whose measurement system is US, so targets are in °F.
  let fahrenheit = Locale(identifier: "en_US")
  let keyValueStore = comfortZoneKeyValueStore()

  func makeStore(_ state: DashboardFeature.State) -> TestStoreOf<DashboardFeature> {
    TestStore(initialState: state) {
      DashboardFeature()
    } withDependencies: { [keyValueStore, fahrenheit] in
      $0.keyValueStore = keyValueStore
      $0.locale = fahrenheit
    }
  }

  /// A dashboard of Willow House with the climate card's sheet of the zone `id` open.
  func stateWithCardSheet(of id: UUID) throws -> DashboardFeature.State {
    var state = DashboardFeature.State(home: InventedHome.home(), expandedZoneIDs: [id])
    state.destination = .cardSheet(
      CardSheetFeature.State(kind: .climate, zone: try InventedHome.zone(id), values: [:])
    )
    return state
  }

  /// A dashboard of Willow House with the climate sheet of the zone `id`
  /// open over its card's sheet.
  func stateWithClimateSheet(of id: UUID) throws -> DashboardFeature.State {
    var state = try stateWithCardSheet(of: id)
    let sheet = ClimateSheetFeature.State(
      zone: try InventedHome.zone(id),
      isApplying: false,
      locale: fahrenheit
    )
    state.destination?.modify(\.cardSheet) { $0.destination = .climate(sheet) }
    return state
  }

  /// `action` for the climate sheet over the card's sheet.
  func climate(_ action: ClimateSheetFeature.Action.View) -> DashboardFeature.Action {
    .destination(.presented(.cardSheet(.destination(.presented(.climate(.view(action)))))))
  }

  /// The climate sheet of `state`.
  func climateSheet(in state: DashboardFeature.State) throws -> ClimateSheetFeature.State {
    guard case .cardSheet(let cardSheet) = state.destination, case .climate(let sheet) = cardSheet.destination
    else {
      throw SheetMissing()
    }
    return sheet
  }

  struct SheetMissing: Error {}

  /// A sheet of a zone "Annex" with a heat pump on one accessory, whose fan
  /// has no swing mode, and a fan alone.
  func annexSheet() throws -> ClimateSheetFeature.State {
    let heatPump = InventedHome.accessory(
      UUID(60),
      "Heat Pump",
      room: nil,
      services: [
        Z.service(600, .thermostat, [.targetHeatingCooling, .targetTemperature]),
        Z.service(610, .fan, [.active, .rotationSpeed]),
      ]
    )
    let fan = Z.fan(70, "Ceiling Fan", characteristics: [.powerState])
    return ClimateSheetFeature.State(
      zone: try Z.zone([("Annex", [heatPump, fan])]),
      isApplying: false,
      locale: fahrenheit
    )
  }

  @Test
  func opensOnFansOnly() async throws {
    let store = makeStore(try stateWithCardSheet(of: ZoneID.downstairs))
    let zone = try InventedHome.zone(ZoneID.downstairs)

    await store.send(.destination(.presented(.cardSheet(.view(.configureButtonTapped))))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination = .climate(
          ClimateSheetFeature.State(zone: zone, isApplying: false, locale: self.fahrenheit)
        )
      }
    }

    let sheet = try climateSheet(in: store.state)
    #expect(sheet.title == "Climate · Downstairs")
    #expect(sheet.configuration == .fansOnly)
    // 21 °C for both targets, then the defaults of Fans Only: Low, and
    // oscillation, because the lounge heat pump has a swing mode.
    #expect(
      sheet.settings
        == ClimateSettings(primaryTemperature: 21, secondaryTemperature: 21, fanSpeed: .low, oscillates: true)
    )
    #expect(sheet.showsFanSpeed)
    #expect(sheet.fanSpeeds == [.low, .medium, .high])
    #expect(!sheet.showsTarget)
    #expect(sheet.canApply)

    // A zone with only a radiator opens on the first that fits.
    let radiator = Z.thermostat(50, "Radiator", characteristics: [.targetHeatingCooling])
    let radiatorSheet = ClimateSheetFeature.State(
      zone: try Z.zone([("Annex", [radiator])]),
      isApplying: false,
      locale: fahrenheit
    )
    #expect(radiatorSheet.configuration == .allOff)
    #expect(!radiatorSheet.showsSettings)
  }

  @Test
  func aConfigurationThatDoesNotFitCannotBeChosen() async throws {
    // Upstairs has two fans alone and a radiator, and no heat pump.
    let store = makeStore(try stateWithClimateSheet(of: ZoneID.upstairs))
    let sheet = try climateSheet(in: store.state)
    #expect(sheet.canChoose(.allOff))
    #expect(sheet.canChoose(.fansOnly))
    #expect(!sheet.canChoose(.cool))
    #expect(sheet.canChoose(.heatOil))
    #expect(!sheet.canChoose(.heatElectric))
    #expect(!sheet.canChoose(.heatBoth))

    // A change of the state would fail the exhaustive store.
    await store.send(climate(.configurationTapped(.cool)))
    await store.send(climate(.configurationTapped(.heatBoth)))
  }

  @Test
  func choosingCoolSetsItsDefaults() async throws {
    let store = makeStore(try stateWithClimateSheet(of: ZoneID.downstairs))

    await store.send(climate(.configurationTapped(.cool))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination?.modify(\.climate) {
          $0.configuration = .cool
          $0.settings.primaryTemperature = ClimateTemperature.celsius(
            fromDisplay: 72,
            locale: self.fahrenheit
          )
          $0.settings.fanSpeed = .auto
        }
      }
    }

    let sheet = try climateSheet(in: store.state)
    #expect(sheet.showsTarget)
    #expect(!sheet.showsRadiatorTarget)
    #expect(sheet.targetTitle == "Target")
    #expect(sheet.text(of: .primary) == "72°F")
    #expect(sheet.fanSpeeds == [.auto, .low, .medium, .high])
    #expect(sheet.settings.oscillates)

    // Heat (Oil) uses no fan, so the fan's settings go.
    await store.send(climate(.configurationTapped(.heatOil))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination?.modify(\.climate) { $0.configuration = .heatOil }
      }
    }
    let heatOil = try climateSheet(in: store.state)
    #expect(heatOil.showsTarget)
    #expect(!heatOil.showsFanSpeed)
    #expect(!heatOil.showsOscillation)
  }

  @Test
  func heatBothShowsTwoTargets() async throws {
    let store = makeStore(try stateWithClimateSheet(of: ZoneID.downstairs))

    await store.send(climate(.configurationTapped(.heatBoth))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination?.modify(\.climate) {
          $0.configuration = .heatBoth
          $0.settings.fanSpeed = .auto
        }
      }
    }

    let sheet = try climateSheet(in: store.state)
    #expect(sheet.showsTarget)
    #expect(sheet.showsRadiatorTarget)
    #expect(sheet.targetTitle == "Heat pump target")
    #expect(sheet.radiatorTargetTitle == "Radiator target")
    // 21 °C is 69.8 °F.
    #expect(sheet.text(of: .primary) == "70°F")
    #expect(sheet.text(of: .radiator) == "70°F")

    // Each target steps on its own.
    await store.send(climate(.targetStepped(.radiator, up: false))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination?.modify(\.climate) {
          $0.settings.secondaryTemperature = ClimateTemperature.celsius(
            fromDisplay: 69,
            locale: self.fahrenheit
          )
        }
      }
    }
    #expect(try climateSheet(in: store.state).text(of: .radiator) == "69°F")
    #expect(try climateSheet(in: store.state).text(of: .primary) == "70°F")
  }

  @Test
  func oscillationShowsOnlyWhereTheZoneHasIt() async throws {
    // The lounge heat pump of Downstairs has a swing mode.
    let store = makeStore(try stateWithClimateSheet(of: ZoneID.downstairs))
    #expect(try climateSheet(in: store.state).showsOscillation)

    await store.send(climate(.oscillationChanged(false))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination?.modify(\.climate) { $0.settings.oscillates = false }
      }
    }

    // Annex's fans have no swing mode, so oscillation neither shows nor starts on.
    let annexState = try annexSheet()
    let annex = TestStore(initialState: annexState) {
      ClimateSheetFeature()
    }
    #expect(annex.state.configuration == .fansOnly)
    #expect(!annex.state.showsOscillation)
    #expect(!annex.state.settings.oscillates)

    // A change of the state would fail the exhaustive store.
    await annex.send(.view(.oscillationChanged(true)))
  }

  @Test
  func aStepMovesOneDegree() async throws {
    let store = makeStore(try stateWithClimateSheet(of: ZoneID.downstairs))
    await store.send(climate(.configurationTapped(.heatElectric))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination?.modify(\.climate) {
          $0.configuration = .heatElectric
          $0.settings.fanSpeed = .auto
        }
      }
    }

    // 21 °C is 69.8 °F, which rounds to 70 °F, so a step up is 71 °F.
    await store.send(climate(.targetStepped(.primary, up: true))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination?.modify(\.climate) {
          $0.settings.primaryTemperature = ClimateTemperature.celsius(
            fromDisplay: 71,
            locale: self.fahrenheit
          )
        }
      }
    }
    #expect(try climateSheet(in: store.state).text(of: .primary) == "71°F")

    await store.send(climate(.targetStepped(.primary, up: false))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination?.modify(\.climate) {
          $0.settings.primaryTemperature = ClimateTemperature.celsius(
            fromDisplay: 70,
            locale: self.fahrenheit
          )
        }
      }
    }
    #expect(try climateSheet(in: store.state).text(of: .primary) == "70°F")

    // Heat (Electric) has no radiator target, so it does not step.
    await store.send(climate(.targetStepped(.radiator, up: true)))

    // In a metric locale, a step is 1 °C.
    var metric = ClimateSheetFeature.State(
      zone: try InventedHome.zone(ZoneID.upstairs),
      isApplying: false,
      locale: Locale(identifier: "de_DE")
    )
    metric.configuration = .heatOil
    let metricStore = TestStore(initialState: metric) {
      ClimateSheetFeature()
    }
    await metricStore.send(.view(.targetStepped(.primary, up: true))) {
      $0.settings.primaryTemperature = 22
    }
  }

  @Test
  func appliesToListsOnlyTheAccessoriesThatChange() async throws {
    let annex = try annexSheet()
    let store = TestStore(initialState: annex) {
      ClimateSheetFeature()
    }
    // Fans Only runs the heat pump's fan and the fan alone.
    #expect(store.state.appliesTo.map(\.displayName) == ["Annex - Heat Pump", "Annex - Ceiling Fan"])
    #expect(store.state.appliesTo.map(\.kind.label) == ["Heat pump", "Fan"])

    // Cool leaves the fan alone as it is.
    await store.send(.view(.configurationTapped(.cool))) {
      $0.configuration = .cool
      $0.settings.primaryTemperature = ClimateTemperature.celsius(fromDisplay: 72, locale: self.fahrenheit)
      $0.settings.fanSpeed = .auto
    }
    #expect(store.state.appliesTo.map(\.displayName) == ["Annex - Heat Pump"])

    // Downstairs with Heat (Oil): the radiator heats, and the heat pumps stop.
    let downstairs = try climateSheet(in: try stateWithClimateSheet(of: ZoneID.downstairs))
    var heatOil = downstairs
    heatOil.configuration = .heatOil
    #expect(
      heatOil.appliesTo.map(\.displayName) == [
        "Lounge - Lounge Heat Pump", "Kitchen - Kitchen Radiator", "Hall - Hall Mini Split",
      ]
    )
    #expect(heatOil.appliesTo.map(\.kind.label) == ["Heat pump", "Radiator", "Heat pump"])
  }

  @Test
  func applyHandsThePlanToTheRoot() async throws {
    let store = makeStore(try stateWithClimateSheet(of: ZoneID.downstairs))
    // Fans Only at Low, with oscillation. The heat pumps have fan mode
    // switches, so nothing writes to their thermostats.
    let rooms = [
      RoomWrites(
        roomID: R.lounge,
        writes: [
          PlannedWrite(
            characteristicID: C.loungeFanModePower,
            value: .bool(true),
            accessoryID: A.loungeHeatPump,
            accessoryDisplayName: "Lounge - Lounge Heat Pump"
          ),
          PlannedWrite(
            characteristicID: C.loungeRotationSpeed,
            value: .double(33),
            accessoryID: A.loungeHeatPump,
            accessoryDisplayName: "Lounge - Lounge Heat Pump"
          ),
          PlannedWrite(
            characteristicID: C.loungeSwingMode,
            value: .int(1),
            accessoryID: A.loungeHeatPump,
            accessoryDisplayName: "Lounge - Lounge Heat Pump"
          ),
        ]
      ),
      RoomWrites(
        roomID: R.kitchen,
        writes: [
          PlannedWrite(
            characteristicID: C.kitchenTargetHeatingCooling,
            value: .int(0),
            accessoryID: A.kitchenRadiator,
            accessoryDisplayName: "Kitchen - Kitchen Radiator"
          )
        ]
      ),
      RoomWrites(
        roomID: R.hall,
        writes: [
          PlannedWrite(
            characteristicID: C.fanOnlyModePower,
            value: .bool(true),
            accessoryID: A.hallMiniSplit,
            accessoryDisplayName: "Hall - Hall Mini Split"
          ),
          PlannedWrite(
            characteristicID: C.hallFanRotationSpeed,
            value: .double(33),
            accessoryID: A.hallMiniSplit,
            accessoryDisplayName: "Hall - Hall Mini Split"
          ),
        ]
      ),
    ]

    await store.send(climate(.applyButtonTapped))

    await store.receive(\.destination.cardSheet.destination.climate.delegate)
    // Apply closes both sheets.
    await store.receive(\.destination.cardSheet.delegate) {
      $0.destination = nil
    }
    await store.receive(\.delegate, .apply(zoneID: ZoneID.downstairs, rooms: rooms))
  }

  @Test
  func cancelWritesNothing() async throws {
    // The store has no `homeKitWriter`, so a write would fail the test.
    let store = makeStore(try stateWithClimateSheet(of: ZoneID.downstairs))

    await store.send(climate(.cancelButtonTapped))

    // Only the climate sheet closes, and nothing goes to the root.
    await store.receive(\.destination.cardSheet.destination.dismiss) {
      $0.destination?.modify(\.cardSheet) { $0.destination = nil }
    }
  }

  @Test
  func anUpdateOfTheHomeGivesTheSheetItsZone() async throws {
    let store = makeStore(try stateWithClimateSheet(of: ZoneID.downstairs))
    var renamed = try InventedHome.zone(ZoneID.downstairs)
    renamed.name = "Ground Floor"

    // The same characteristics, so no watch starts again.
    await store.send(.destination(.presented(.cardSheet(.zoneUpdated(renamed))))) {
      $0.destination?.modify(\.cardSheet) {
        $0.zone = renamed
        $0.destination?.modify(\.climate) { $0.zone = renamed }
      }
    }
    #expect(try climateSheet(in: store.state).title == "Climate · Ground Floor")
  }

  @Test
  func applyIsOffWhileTheZoneApplies() async throws {
    var state = try stateWithClimateSheet(of: ZoneID.downstairs)
    state.setApplyingZoneIDs([ZoneID.downstairs])
    let store = makeStore(state)
    #expect(try !climateSheet(in: store.state).canApply)

    // A delegate action would fail the exhaustive store.
    await store.send(climate(.applyButtonTapped))
  }

  @Test
  func choosingAFanSpeedSetsIt() async throws {
    let store = makeStore(try stateWithClimateSheet(of: ZoneID.downstairs))

    await store.send(climate(.fanSpeedChanged(.high))) {
      $0.destination?.modify(\.cardSheet) {
        $0.destination?.modify(\.climate) { $0.settings.fanSpeed = .high }
      }
    }
    // Fans Only offers no Auto, so a change of the state would fail the exhaustive store.
    await store.send(climate(.fanSpeedChanged(.auto)))
  }

  @Test
  func aConfigurationThatWritesNothingTurnsApplyOff() async throws {
    // A radiator with no target heating cooling: All Off fits, and writes nothing.
    let radiator = Z.thermostat(50, "Radiator", characteristics: [.currentTemperature])
    let state = ClimateSheetFeature.State(
      zone: try Z.zone([("Annex", [radiator])]),
      isApplying: false,
      locale: fahrenheit
    )
    let store = TestStore(initialState: state) {
      ClimateSheetFeature()
    }
    #expect(store.state.configuration == .allOff)
    #expect(store.state.rooms.isEmpty)
    #expect(store.state.appliesTo.isEmpty)
    #expect(!store.state.canApply)

    // A delegate action would fail the exhaustive store.
    await store.send(.view(.applyButtonTapped))
  }
}
