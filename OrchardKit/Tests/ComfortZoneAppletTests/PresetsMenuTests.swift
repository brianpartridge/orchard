import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import SQLiteData
import Testing

@testable import ComfortZoneApplet

/// The presets menu of each zone, and what a tap on a preset does. The
/// rules are *Presets* in `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct PresetsMenuTests {
  typealias A = InventedHome.AccessoryID
  typealias C = InventedHome.CharacteristicID
  typealias R = InventedHome.RoomID
  typealias ZoneID = InventedHome.ZoneID

  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let fake = FakeWrites()
  let keyValueStore = comfortZoneKeyValueStore()
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  func preset(
    _ id: Int,
    _ name: String,
    climateMode: ClimateConfiguration? = nil,
    primaryTemperature: Double? = nil,
    secondaryTemperature: Double? = nil,
    fanSpeed: FanSpeed? = nil,
    oscillates: Bool? = nil,
    lightsMode: LightsMode? = nil,
    brightness: Int? = nil,
    deletedAt: Date? = nil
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
      createdAt: created,
      updatedAt: created,
      deletedAt: deletedAt
    )
  }

  var coolDown: Preset {
    preset(-1, "Cool Down", climateMode: .cool, primaryTemperature: 22, fanSpeed: .auto, oscillates: true)
  }
  var warmEvening: Preset {
    preset(-2, "Warm Evening", climateMode: .heatOil, primaryTemperature: 20)
  }
  var reading: Preset {
    preset(-3, "Reading", lightsMode: .dim, brightness: 40)
  }
  var night: Preset {
    preset(-4, "Night", lightsMode: .off)
  }

  func seed(_ presets: Preset...) throws {
    try database.write { db in
      try Preset.insert { presets }.execute(db)
    }
  }

  /// A dashboard of Willow House that lists the presets of the test's database.
  func makeStore() async throws -> TestStoreOf<DashboardFeature> {
    let state = DashboardFeature.State(
      home: InventedHome.home(),
      presets: FetchAll(Preset.listed, database: database)
    )
    let store = TestStore(initialState: state) {
      DashboardFeature()
    } withDependencies: { [keyValueStore] in
      $0.keyValueStore = keyValueStore
    }
    try await store.state.presets.load()
    return store
  }

  func menu(of zoneID: UUID, in state: DashboardFeature.State) -> DashboardFeature.PresetsMenu? {
    state.rows.first { $0.id == zoneID }?.presetsMenu
  }

  @Test
  func listsThePresetsThatFit() async throws {
    try seed(
      warmEvening,
      coolDown,
      reading,
      preset(-5, "Old Breeze", climateMode: .fansOnly, fanSpeed: .low, oscillates: false, deletedAt: created)
    )
    let store = try await makeStore()

    // Downstairs has heat pumps, a radiator and lights, so everything that
    // is not deleted fits, in name order.
    let downstairs = try #require(menu(of: ZoneID.downstairs, in: store.state))
    #expect(
      downstairs.presets == [
        .init(id: UUID(-1), name: "Cool Down", symbol: "snowflake"),
        .init(id: UUID(-3), name: "Reading", symbol: "lightbulb.max"),
        .init(id: UUID(-2), name: "Warm Evening", symbol: "flame.fill"),
      ]
    )
    #expect(downstairs.symbol == "bookmark.fill")
    #expect(!downstairs.isApplying)
    #expect(downstairs.accessibilityValue == "3 presets fit")

    // Upstairs has no heat pump, so Cool does not fit.
    #expect(menu(of: ZoneID.upstairs, in: store.state)?.presets.map(\.name) == ["Reading", "Warm Evening"])
  }

  @Test
  func aClimatePresetFitsWhenItsConfigurationFits() throws {
    let downstairs = try InventedHome.zone(ZoneID.downstairs)
    let upstairs = try InventedHome.zone(ZoneID.upstairs)
    let garden = try InventedHome.zone(ZoneID.garden)
    let heatBoth = preset(
      -6,
      "Both",
      climateMode: .heatBoth,
      primaryTemperature: 21,
      secondaryTemperature: 20,
      fanSpeed: .medium,
      oscillates: false
    )
    let fansOnly = preset(-7, "Breeze", climateMode: .fansOnly, fanSpeed: .high, oscillates: true)

    // Cool and Heat (Both) need a heat pump, which only Downstairs has.
    #expect(coolDown.fits(downstairs))
    #expect(!coolDown.fits(upstairs))
    #expect(heatBoth.fits(downstairs))
    #expect(!heatBoth.fits(upstairs))
    // Heat (Oil) needs a radiator, and Fans Only a fan.
    #expect(warmEvening.fits(upstairs))
    #expect(fansOnly.fits(upstairs))
    // The garden has no climate accessory.
    #expect(!warmEvening.fits(garden))
    #expect(!fansOnly.fits(garden))
  }

  @Test
  func aClimatePresetAppliesItsSettings() throws {
    let upstairs = try InventedHome.zone(ZoneID.upstairs)

    #expect(
      warmEvening.writes(for: upstairs)
        == ClimatePlan.writes(
          for: .heatOil,
          settings: ClimateSettings(primaryTemperature: 20),
          accessories: ClimateClassifier.accessories(in: upstairs)
        )
    )
    #expect(
      coolDown.writes(for: try InventedHome.zone(ZoneID.downstairs))
        == ClimatePlan.writes(
          for: .cool,
          settings: ClimateSettings(primaryTemperature: 22, fanSpeed: .auto, oscillates: true),
          accessories: ClimateClassifier.accessories(in: try InventedHome.zone(ZoneID.downstairs))
        )
    )
  }

  @Test
  func aLightsPresetNeedsALight() throws {
    #expect(reading.fits(try InventedHome.zone(ZoneID.downstairs)))
    #expect(reading.fits(try InventedHome.zone(ZoneID.upstairs)))
    #expect(!reading.fits(try InventedHome.zone(ZoneID.garden)))
    #expect(!night.fits(try InventedHome.zone(ZoneID.entry)))
  }

  @Test
  func aPresetThatNeedsANewerVersionFitsNoZone() async throws {
    try seed(
      preset(-8, "Boost", climateMode: .unknown("boost")),
      preset(-9, "Glow", lightsMode: .dim),
      preset(-10, "Everything", climateMode: .allOff, lightsMode: .off),
      preset(-11, "Sunrise", lightsMode: .unknown("sunrise"))
    )
    let store = try await makeStore()

    #expect(store.state.presets.wrappedValue.map(\.content) == Array(repeating: .needsNewerVersion, count: 4))
    #expect(menu(of: ZoneID.downstairs, in: store.state)?.presets == [])
    #expect(menu(of: ZoneID.upstairs, in: store.state)?.presets == [])

    // A tap would hand writes to the root, which would fail the exhaustive store.
    await store.send(.view(.presetTapped(zoneID: ZoneID.downstairs, presetID: UUID(-8))))
  }

  @Test
  func noPresetSaysSo() async throws {
    let store = try await makeStore()

    let downstairs = try #require(menu(of: ZoneID.downstairs, in: store.state))
    #expect(downstairs.presets == [])
    #expect(downstairs.symbol == "bookmark")
    #expect(downstairs.noPresetsText == "No presets fit Downstairs")
    #expect(downstairs.accessibilityValue == "No presets fit Downstairs")

    // A preset that fits no zone of the garden leaves it with none too.
    try seed(coolDown)
    try await store.state.presets.load()
    #expect(menu(of: ZoneID.garden, in: store.state)?.noPresetsText == "No presets fit Garden")
    #expect(menu(of: ZoneID.garden, in: store.state)?.presets == [])
  }

  @Test
  func tappingAPresetAppliesIt() async throws {
    try seed(night, preset(-5, "Old Night", lightsMode: .off, deletedAt: created))
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    } withDependencies: { [database, fake, keyValueStore] in
      $0.defaultDatabase = database
      $0.homeKitWriter.write = fake.write
      $0.keyValueStore = keyValueStore
      $0.locale = Locale(identifier: "en_US")
    }
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home()])
    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = InventedHome.id
      $0.dashboard = DashboardFeature.State(
        home: InventedHome.home(),
        presets: FetchAll(Preset.listed, database: self.database),
        favorites: FetchAll(FavoriteZone.live, database: self.database)
      )
    }
    try await store.state.dashboard?.presets.load()
    // The root's dashboard lists only the presets that are not deleted.
    #expect(
      store.state.dashboard.flatMap { menu(of: ZoneID.downstairs, in: $0) }?.presets.map(\.name) == ["Night"]
    )
    var writes = fake.writes.makeAsyncIterator()

    await store.send(.dashboard(.view(.presetTapped(zoneID: ZoneID.downstairs, presetID: UUID(-4)))))
    await store.receive(\.dashboard.delegate) {
      $0.applyingZoneIDs = [ZoneID.downstairs]
      $0.dashboard?.setApplyingZoneIDs([ZoneID.downstairs])
    }
    // While it applies, the menu shows its progress and is off, and a second tap does nothing.
    let applying = store.state.dashboard.flatMap { menu(of: ZoneID.downstairs, in: $0) }
    #expect(applying?.isApplying == true)
    #expect(applying?.accessibilityValue == "Applying")
    await store.send(.dashboard(.view(.presetTapped(zoneID: ZoneID.downstairs, presetID: UUID(-4)))))

    // Off writes the power of each light in the kitchen, in name order.
    let first = try #require(await writes.next())
    #expect(first.id == C.kitchenLightPower)
    #expect(first.value == .bool(false))
    first.succeed()
    let second = try #require(await writes.next())
    #expect(second.id == C.pantryLightPower)
    #expect(second.value == .bool(false))
    second.fail()

    await store.receive(\.applyFinished) {
      $0.applyingZoneIDs = []
      $0.dashboard?.setApplyingZoneIDs([])
      $0.alert = .accessoriesDidNotChange(names: "Kitchen - Pantry Light")
    }
  }

  @Test
  func aPresetFromAnotherDeviceApplies() async throws {
    let store = try await makeStore()
    #expect(menu(of: ZoneID.downstairs, in: store.state)?.presets == [])

    // The sync engine inserts a row with a new id, as another device saved it.
    try seed(preset(-20, "Synced Night", lightsMode: .off))
    try await store.state.presets.load()

    #expect(
      menu(of: ZoneID.downstairs, in: store.state)?.presets == [
        .init(id: UUID(-20), name: "Synced Night", symbol: "lightbulb.slash")
      ]
    )
    await store.send(.view(.presetTapped(zoneID: ZoneID.downstairs, presetID: UUID(-20))))
    await store.receive(
      \.delegate,
      .apply(
        zoneID: ZoneID.downstairs,
        rooms: [
          RoomWrites(
            roomID: R.kitchen,
            writes: [
              PlannedWrite(
                characteristicID: C.kitchenLightPower,
                value: .bool(false),
                accessoryID: A.kitchenLight,
                accessoryDisplayName: "Kitchen - Kitchen Light"
              ),
              PlannedWrite(
                characteristicID: C.pantryLightPower,
                value: .bool(false),
                accessoryID: A.pantryLight,
                accessoryDisplayName: "Kitchen - Pantry Light"
              ),
            ]
          )
        ]
      )
    )
  }

  @Test
  func aPresetThatDoesNotFitTheZoneAppliesNothing() async throws {
    try seed(coolDown)
    let store = try await makeStore()

    // A delegate action would fail the exhaustive store.
    await store.send(.view(.presetTapped(zoneID: ZoneID.upstairs, presetID: UUID(-1))))
  }

  @Test
  func noDatabaseHidesPresets() async throws {
    // No `\.defaultDatabase`: a read of the database would fail the test.
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .unavailable)) {
      RootFeature()
    } withDependencies: { [keyValueStore] in
      $0.comfortZoneDatabaseStatus = .unavailable
      $0.keyValueStore = keyValueStore
      $0.locale = Locale(identifier: "en_US")
    }
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home()])
    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = InventedHome.id
      $0.dashboard = DashboardFeature.State(home: InventedHome.home())
    }
    #expect(store.state.dashboard?.rows.allSatisfy { $0.presetsMenu == nil } == true)

    // Configure opens the sheets with no Save as Preset.
    let downstairs = try InventedHome.zone(ZoneID.downstairs)
    await store.send(.dashboard(.view(.cardTapped(zoneID: ZoneID.downstairs, kind: .lights)))) {
      $0.dashboard?.destination = .cardSheet(
        CardSheetFeature.State(kind: .lights, zone: downstairs, values: [:])
      )
    }
    await store.send(.dashboard(.destination(.presented(.cardSheet(.view(.configureButtonTapped)))))) {
      $0.dashboard?.destination?.modify(\.cardSheet) {
        $0.destination = .lights(
          LightsSheetFeature.State(zone: downstairs, isApplying: false, savesPresets: false)
        )
      }
    }
    await store.send(.dashboard(.destination(.dismiss))) {
      $0.dashboard?.destination = nil
    }
    await store.send(.dashboard(.view(.cardTapped(zoneID: ZoneID.downstairs, kind: .climate)))) {
      $0.dashboard?.destination = .cardSheet(
        CardSheetFeature.State(kind: .climate, zone: downstairs, values: [:])
      )
    }
    await store.send(.dashboard(.destination(.presented(.cardSheet(.view(.configureButtonTapped)))))) {
      $0.dashboard?.destination?.modify(\.cardSheet) {
        $0.destination = .climate(
          ClimateSheetFeature.State(
            zone: downstairs,
            isApplying: false,
            locale: Locale(identifier: "en_US"),
            savesPresets: false
          )
        )
      }
    }
    guard case .cardSheet(let cardSheet) = store.state.dashboard?.destination,
      case .climate(let climate) = cardSheet.destination
    else {
      Issue.record("No climate sheet")
      return
    }
    #expect(climate.savePreset == nil)

    // A tap from a menu that is not there does nothing.
    await store.send(.dashboard(.view(.presetTapped(zoneID: ZoneID.downstairs, presetID: UUID(-4)))))
  }
}
