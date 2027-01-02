import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import ComfortZoneApplet

/// Save as Preset in the climate sheet and the lights sheet. The rules are
/// *Presets* in `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct SavePresetTests {
  typealias ZoneID = InventedHome.ZoneID

  /// A locale whose measurement system is US, so targets are in °F.
  let fahrenheit = Locale(identifier: "en_US")
  let now = Date(timeIntervalSince1970: 1_797_000_000)
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  func makeClimateStore(_ zoneID: UUID) throws -> TestStoreOf<ClimateSheetFeature> {
    let zone = try InventedHome.zone(zoneID)
    return TestStore(
      initialState: ClimateSheetFeature.State(zone: zone, isApplying: false, locale: fahrenheit)
    ) {
      ClimateSheetFeature()
    } withDependencies: { [database, now] in
      $0.continuousClock = ImmediateClock()
      $0.date.now = now
      $0.defaultDatabase = database
      $0.uuid = .incrementing
    }
  }

  func makeLightsStore(_ zoneID: UUID) throws -> TestStoreOf<LightsSheetFeature> {
    let zone = try InventedHome.zone(zoneID)
    return TestStore(initialState: LightsSheetFeature.State(zone: zone, isApplying: false)) {
      LightsSheetFeature()
    } withDependencies: { [database, now] in
      $0.continuousClock = ImmediateClock()
      $0.date.now = now
      $0.defaultDatabase = database
      $0.uuid = .incrementing
    }
  }

  /// A preset as a save at ``now`` writes it, with the id that the save gives.
  func saved(
    _ id: Int,
    _ name: String,
    climateMode: ClimateConfiguration? = nil,
    primaryTemperature: Double? = nil,
    secondaryTemperature: Double? = nil,
    fanSpeed: FanSpeed? = nil,
    oscillates: Bool? = nil,
    lightsMode: LightsMode? = nil,
    brightness: Int? = nil
  ) -> Preset {
    Preset(
      id: UUID(id),
      name: name,
      climateMode: climateMode,
      primaryTemperature: primaryTemperature,
      secondaryTemperature: secondaryTemperature,
      fanSpeed: fanSpeed,
      oscillates: oscillates,
      lightsMode: lightsMode,
      brightness: brightness,
      createdAt: now,
      updatedAt: now,
      deletedAt: nil
    )
  }

  /// Every row of `presets`, deleted ones too, by id.
  func allPresets() throws -> [Preset] {
    try database.read { db in try Preset.order(by: \.id).fetchAll(db) }
  }

  @Test
  func saveKeepsTheClimateSettings() async throws {
    let store = try makeClimateStore(ZoneID.downstairs)
    let cool = ClimateTemperature.celsius(fromDisplay: 72, locale: fahrenheit)
    await store.send(.view(.configurationTapped(.cool))) {
      $0.configuration = .cool
      $0.settings = ClimateSettings(
        primaryTemperature: cool,
        secondaryTemperature: 21,
        fanSpeed: .auto,
        oscillates: true
      )
    }

    await store.send(.savePreset(.view(.buttonTapped))) {
      $0.savePreset?.isNaming = true
    }
    await store.send(.savePreset(.view(.nameChanged("Evening")))) {
      $0.savePreset?.name = "Evening"
    }
    await store.send(.savePreset(.view(.saveTapped))) {
      $0.savePreset?.isNaming = false
    }
    await store.receive(\.savePreset.delegate, .save(name: "Evening"))
    await store.receive(\.savePreset.add)
    await store.receive(\.savePreset.saved) {
      $0.savePreset?.didSave = true
    }
    await store.receive(\.savePreset.savedEnded) {
      $0.savePreset?.didSave = false
    }

    #expect(
      try allPresets() == [
        saved(0, "Evening", climateMode: .cool, primaryTemperature: cool, fanSpeed: .auto, oscillates: true)
      ]
    )
  }

  @Test
  func saveKeepsOnlyTheFieldsTheConfigurationUses() async throws {
    // The sheet opens on Fans Only, with both targets at 21 °C, Low and oscillation.
    let store = try makeClimateStore(ZoneID.downstairs)
    #expect(
      store.state.settings
        == ClimateSettings(primaryTemperature: 21, secondaryTemperature: 21, fanSpeed: .low, oscillates: true)
    )

    await store.send(.savePreset(.view(.buttonTapped))) {
      $0.savePreset?.isNaming = true
    }
    await store.send(.savePreset(.view(.nameChanged("Breeze")))) {
      $0.savePreset?.name = "Breeze"
    }
    await store.send(.savePreset(.view(.saveTapped))) {
      $0.savePreset?.isNaming = false
    }
    await store.receive(\.savePreset.delegate, .save(name: "Breeze"))
    await store.receive(\.savePreset.add)
    await store.receive(\.savePreset.saved) {
      $0.savePreset?.didSave = true
    }
    await store.receive(\.savePreset.savedEnded) {
      $0.savePreset?.didSave = false
    }

    // Fans Only uses no target, so both stay empty.
    #expect(
      try allPresets() == [saved(0, "Breeze", climateMode: .fansOnly, fanSpeed: .low, oscillates: true)]
    )
  }

  @Test
  func saveKeepsTheLightsMode() async throws {
    let store = try makeLightsStore(ZoneID.downstairs)
    await store.send(.view(.modeTapped(.dim))) {
      $0.mode = .dim
    }
    await store.send(.view(.brightnessChanged(30))) {
      $0.brightness = 30
    }
    await store.send(.savePreset(.view(.buttonTapped))) {
      $0.savePreset?.isNaming = true
    }
    await store.send(.savePreset(.view(.nameChanged("Reading")))) {
      $0.savePreset?.name = "Reading"
    }
    await store.send(.savePreset(.view(.saveTapped))) {
      $0.savePreset?.isNaming = false
    }
    await store.receive(\.savePreset.delegate, .save(name: "Reading"))
    await store.receive(\.savePreset.add)
    await store.receive(\.savePreset.saved) {
      $0.savePreset?.didSave = true
    }
    await store.receive(\.savePreset.savedEnded) {
      $0.savePreset?.didSave = false
    }

    // On keeps no brightness, although the slider still holds 30.
    await store.send(.view(.modeTapped(.on))) {
      $0.mode = .on
    }
    await store.send(.savePreset(.view(.buttonTapped))) {
      $0.savePreset?.isNaming = true
      $0.savePreset?.name = ""
    }
    await store.send(.savePreset(.view(.nameChanged("Bright")))) {
      $0.savePreset?.name = "Bright"
    }
    await store.send(.savePreset(.view(.saveTapped))) {
      $0.savePreset?.isNaming = false
    }
    await store.receive(\.savePreset.delegate, .save(name: "Bright"))
    await store.receive(\.savePreset.add)
    await store.receive(\.savePreset.saved) {
      $0.savePreset?.didSave = true
    }
    await store.receive(\.savePreset.savedEnded) {
      $0.savePreset?.didSave = false
    }

    #expect(
      try allPresets() == [
        saved(0, "Reading", lightsMode: .dim, brightness: 30),
        saved(1, "Bright", lightsMode: .on),
      ]
    )
  }

  @Test
  func aNameOfSpacesCannotBeSaved() async throws {
    let store = try makeLightsStore(ZoneID.downstairs)
    await store.send(.savePreset(.view(.buttonTapped))) {
      $0.savePreset?.isNaming = true
    }
    await store.send(.savePreset(.view(.nameChanged("   ")))) {
      $0.savePreset?.name = "   "
    }
    #expect(store.state.savePreset?.canSave == false)

    // A delegate action would fail the exhaustive store.
    await store.send(.savePreset(.view(.saveTapped)))

    #expect(try allPresets() == [])
  }

  @Test
  func theNameIsTrimmed() async throws {
    let store = try makeLightsStore(ZoneID.downstairs)
    await store.send(.savePreset(.view(.buttonTapped))) {
      $0.savePreset?.isNaming = true
    }
    await store.send(.savePreset(.view(.nameChanged("  Night Light \n")))) {
      $0.savePreset?.name = "  Night Light \n"
    }
    await store.send(.savePreset(.view(.saveTapped))) {
      $0.savePreset?.isNaming = false
    }
    await store.receive(\.savePreset.delegate, .save(name: "Night Light"))
    await store.receive(\.savePreset.add)
    await store.receive(\.savePreset.saved) {
      $0.savePreset?.didSave = true
    }
    await store.receive(\.savePreset.savedEnded) {
      $0.savePreset?.didSave = false
    }

    #expect(try allPresets() == [saved(0, "Night Light", lightsMode: .on)])
  }

  @Test
  func cancelSavesNothing() async throws {
    let store = try makeLightsStore(ZoneID.downstairs)
    await store.send(.savePreset(.view(.buttonTapped))) {
      $0.savePreset?.isNaming = true
    }
    await store.send(.savePreset(.view(.nameChanged("Night")))) {
      $0.savePreset?.name = "Night"
    }

    await store.send(.savePreset(.view(.namingChanged(false)))) {
      $0.savePreset?.isNaming = false
    }

    #expect(try allPresets() == [])
  }

  @Test
  func aZoneWithNoLightCannotSaveALightsPreset() async throws {
    let store = try makeLightsStore(ZoneID.garden)
    #expect(!store.state.canSavePreset)

    // A write, or the "Saved" that follows it, would fail the exhaustive store.
    await store.send(.savePreset(.delegate(.save(name: "Night"))))

    #expect(try allPresets() == [])
  }

  @Test
  func aWriteThatFailsDoesNotSaySaved() async throws {
    // A database with no `presets` table, so the write fails.
    let empty = try DatabaseQueue()
    let zone = try InventedHome.zone(ZoneID.downstairs)
    let store = TestStore(initialState: LightsSheetFeature.State(zone: zone, isApplying: false)) {
      LightsSheetFeature()
    } withDependencies: { [now] in
      $0.continuousClock = ImmediateClock()
      $0.date.now = now
      $0.defaultDatabase = empty
      $0.uuid = .incrementing
    }
    await store.send(.savePreset(.view(.buttonTapped))) {
      $0.savePreset?.isNaming = true
    }
    await store.send(.savePreset(.view(.nameChanged("Night")))) {
      $0.savePreset?.name = "Night"
    }
    await store.send(.savePreset(.view(.saveTapped))) {
      $0.savePreset?.isNaming = false
    }
    await store.receive(\.savePreset.delegate, .save(name: "Night"))

    // The write is logged, and no `saved` follows, or the exhaustive store would fail.
    await store.receive(\.savePreset.add)
    await store.finish()
    #expect(store.state.savePreset?.didSave == false)
  }

  @Test
  func aConfigurationThatDoesNotFitCannotBeSaved() async throws {
    // The garden has no climate accessory, so the sheet's Fans Only does not fit.
    let store = try makeClimateStore(ZoneID.garden)
    #expect(!store.state.canSavePreset)

    // A write, or the "Saved" that follows it, would fail the exhaustive store.
    await store.send(.savePreset(.delegate(.save(name: "Breeze"))))

    #expect(try allPresets() == [])
  }

  @Test
  func savedShowsForTwoSeconds() async throws {
    let clock = TestClock()
    let store = TestStore(initialState: SavePresetFeature.State()) {
      SavePresetFeature()
    } withDependencies: {
      $0.continuousClock = clock
    }

    await store.send(.saved) {
      $0.didSave = true
    }
    await clock.advance(by: .milliseconds(1_999))
    #expect(store.state.didSave)

    await clock.advance(by: .milliseconds(1))
    await store.receive(\.savedEnded) {
      $0.didSave = false
    }
  }

  @Test
  func aSecondSaveShowsSavedForTwoSecondsAgain() async throws {
    let clock = TestClock()
    let store = TestStore(initialState: SavePresetFeature.State()) {
      SavePresetFeature()
    } withDependencies: {
      $0.continuousClock = clock
    }
    await store.send(.saved) {
      $0.didSave = true
    }
    await clock.advance(by: .seconds(1))

    await store.send(.saved)
    await clock.advance(by: .seconds(1))
    #expect(store.state.didSave)

    await clock.advance(by: .seconds(1))
    await store.receive(\.savedEnded) {
      $0.didSave = false
    }
  }
}
