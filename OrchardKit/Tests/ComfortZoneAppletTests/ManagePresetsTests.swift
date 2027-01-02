import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import SQLiteData
import Testing

@testable import ComfortZoneApplet

/// Manage Presets and Recently Deleted. The rules are *Presets* in
/// `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct ManagePresetsTests {
  typealias ZoneID = InventedHome.ZoneID

  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let now = Date(timeIntervalSince1970: 1_796_200_000)
  let locale = Locale(identifier: "en_US")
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
    // 72 °F.
    preset(-1, "Cool Down", climateMode: .cool, primaryTemperature: 22.2, fanSpeed: .auto, oscillates: true)
  }
  var warmEvening: Preset {
    preset(-2, "Warm Evening", climateMode: .heatOil, primaryTemperature: 20)
  }
  var reading: Preset {
    preset(-3, "Reading", lightsMode: .dim, brightness: 40)
  }

  func seed(_ presets: Preset...) throws {
    try database.write { db in
      try Preset.insert { presets }.execute(db)
    }
  }

  /// The row of `id` in the database, deleted or not.
  func row(_ id: Int) throws -> Preset? {
    try database.read { db in
      try Preset.where { $0.id.eq(UUID(id)) }.fetchOne(db)
    }
  }

  /// Manage Presets with the presets of the test's database, at the time ``now``.
  func makeStore() async throws -> TestStoreOf<ManagePresetsFeature> {
    let store = TestStore(
      initialState: ManagePresetsFeature.State(
        presets: FetchAll(Preset.listed, database: database),
        locale: locale
      )
    ) {
      ManagePresetsFeature()
    } withDependencies: { [database, now] in
      $0.defaultDatabase = database
      $0.date.now = now
    }
    try await store.state.presets.load()
    return store
  }

  /// Recently Deleted with the deleted presets of the test's database, at the time ``now``.
  func makeRecentlyDeletedStore() async throws -> TestStoreOf<RecentlyDeletedFeature> {
    let store = TestStore(
      initialState: RecentlyDeletedFeature.State(
        presets: FetchAll(Preset.recentlyDeleted, database: database),
        locale: locale
      )
    ) {
      RecentlyDeletedFeature()
    } withDependencies: { [database, now] in
      $0.defaultDatabase = database
      $0.date.now = now
    }
    try await store.state.presets.load()
    return store
  }

  /// A root with Willow House on its dashboard and the presets of the test's database.
  func makeRootStore(databaseStatus: ComfortZoneDatabaseStatus = .open) async -> TestStoreOf<RootFeature> {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: databaseStatus)) {
      RootFeature()
    } withDependencies: { [database, keyValueStore, locale] in
      if databaseStatus == .open {
        $0.defaultDatabase = database
      }
      $0.keyValueStore = keyValueStore
      $0.locale = locale
    }
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home()])
    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = InventedHome.id
      $0.dashboard = DashboardFeature.State(
        home: InventedHome.home(),
        presets: databaseStatus == .open ? FetchAll(Preset.listed, database: self.database) : nil,
        favorites: databaseStatus == .open ? FetchAll(FavoriteZone.live, database: self.database) : nil
      )
    }
    return store
  }

  @Test
  func listsPresetsInNameOrder() async throws {
    try seed(
      warmEvening,
      coolDown,
      preset(-4, "Preset 10", lightsMode: .on),
      preset(-5, "Preset 2", lightsMode: .off),
      reading,
      preset(-6, "Old Breeze", climateMode: .fansOnly, fanSpeed: .low, oscillates: false, deletedAt: created)
    )
    let store = try await makeStore()

    // As Finder sorts names, so "Preset 2" comes before "Preset 10". A deleted preset is not listed.
    #expect(
      store.state.rows.map(\.name) == ["Cool Down", "Preset 2", "Preset 10", "Reading", "Warm Evening"]
    )
  }

  @Test
  func aPresetShowsItsSummary() async throws {
    try seed(
      coolDown,
      warmEvening,
      reading,
      preset(
        -4,
        "Both",
        climateMode: .heatBoth,
        primaryTemperature: 21,
        secondaryTemperature: 20,
        fanSpeed: .medium,
        oscillates: false
      ),
      preset(-5, "Breeze", climateMode: .fansOnly, fanSpeed: .low, oscillates: false),
      preset(-6, "Off", climateMode: .allOff),
      preset(-7, "Bright", lightsMode: .on)
    )
    let store = try await makeStore()

    #expect(
      store.state.rows == [
        PresetRow(
          id: UUID(-4),
          name: "Both",
          symbol: "flame.circle.fill",
          summary: "Climate: Heat (Both) · 70°F · radiator 68°F · fan medium"
        ),
        PresetRow(id: UUID(-5), name: "Breeze", symbol: "fan.fill", summary: "Climate: Fans Only · fan low"),
        PresetRow(id: UUID(-7), name: "Bright", symbol: "lightbulb.fill", summary: "Lights: On"),
        PresetRow(
          id: UUID(-1),
          name: "Cool Down",
          symbol: "snowflake",
          summary: "Climate: Cool · 72°F · fan auto · oscillate"
        ),
        PresetRow(id: UUID(-6), name: "Off", symbol: "power", summary: "Climate: All Off"),
        PresetRow(id: UUID(-3), name: "Reading", symbol: "lightbulb.max", summary: "Lights: Dim 40%"),
        PresetRow(
          id: UUID(-2),
          name: "Warm Evening",
          symbol: "flame.fill",
          summary: "Climate: Heat (Oil) · 68°F"
        ),
      ]
    )
  }

  @Test
  func aPresetFromANewerBuildSaysSo() async throws {
    let boost = preset(-8, "Boost", climateMode: .unknown("boost"), primaryTemperature: 25)
    try seed(boost)
    let store = try await makeStore()

    #expect(
      store.state.rows == [
        PresetRow(
          id: UUID(-8),
          name: "Boost",
          symbol: "slider.horizontal.3",
          summary: "Needs a newer version"
        )
      ]
    )

    // It can still be renamed, and keeps what this build does not know.
    await store.send(.view(.renameButtonTapped(UUID(-8)))) {
      $0.renamingID = UUID(-8)
      $0.isRenaming = true
      $0.name = "Boost"
    }
    await store.send(.view(.nameChanged("Turbo"))) {
      $0.name = "Turbo"
    }
    await store.send(.view(.saveTapped)) {
      $0.renamingID = nil
      $0.isRenaming = false
    }
    await store.finish()
    var renamed = boost
    renamed.name = "Turbo"
    renamed.updatedAt = now
    #expect(try row(-8) == renamed)

    // It can be deleted and restored too.
    await store.send(.view(.deleteButtonTapped(UUID(-8))))
    await store.finish()
    var deleted = renamed
    deleted.deletedAt = now
    #expect(try row(-8) == deleted)

    let recentlyDeleted = try await makeRecentlyDeletedStore()
    #expect(recentlyDeleted.state.rows.map(\.summary) == ["Needs a newer version"])
    await recentlyDeleted.send(.view(.restoreButtonTapped(UUID(-8))))
    await recentlyDeleted.finish()
    #expect(try row(-8) == renamed)
  }

  @Test
  func renameKeepsTheSettings() async throws {
    try seed(coolDown, reading)
    let store = try await makeStore()

    await store.send(.view(.renameButtonTapped(UUID(-1)))) {
      $0.renamingID = UUID(-1)
      $0.isRenaming = true
      $0.name = "Cool Down"
    }
    // A name of spaces cannot be saved.
    await store.send(.view(.nameChanged("   "))) {
      $0.name = "   "
    }
    #expect(!store.state.canSave)
    await store.send(.view(.saveTapped))
    // The name is trimmed.
    await store.send(.view(.nameChanged("  Chill \n"))) {
      $0.name = "  Chill \n"
    }
    await store.send(.view(.saveTapped)) {
      $0.renamingID = nil
      $0.isRenaming = false
    }
    await store.finish()
    try await store.state.presets.load()

    var renamed = coolDown
    renamed.name = "Chill"
    renamed.updatedAt = now
    #expect(try row(-1) == renamed)
    #expect(try row(-3) == reading)
    #expect(store.state.rows.map(\.name) == ["Chill", "Reading"])
  }

  @Test
  func cancelRenamesNothing() async throws {
    try seed(coolDown)
    let store = try await makeStore()

    await store.send(.view(.renameButtonTapped(UUID(-1)))) {
      $0.renamingID = UUID(-1)
      $0.isRenaming = true
      $0.name = "Cool Down"
    }
    await store.send(.view(.nameChanged("Chill"))) {
      $0.name = "Chill"
    }
    await store.send(.view(.renamingChanged(false))) {
      $0.isRenaming = false
    }
    await store.finish()

    #expect(try row(-1) == coolDown)
  }

  @Test
  func saveAfterTheAlertClosesRenames() async throws {
    try seed(coolDown)
    let store = try await makeStore()

    await store.send(.view(.renameButtonTapped(UUID(-1)))) {
      $0.renamingID = UUID(-1)
      $0.isRenaming = true
      $0.name = "Cool Down"
    }
    await store.send(.view(.nameChanged("Chill"))) {
      $0.name = "Chill"
    }
    // SwiftUI closes the alert before it runs Save's action.
    await store.send(.view(.renamingChanged(false))) {
      $0.isRenaming = false
    }
    await store.send(.view(.saveTapped)) {
      $0.renamingID = nil
    }
    await store.finish()

    var renamed = coolDown
    renamed.name = "Chill"
    renamed.updatedAt = now
    #expect(try row(-1) == renamed)
  }

  @Test
  func deleteMovesItToRecentlyDeleted() async throws {
    try seed(coolDown, reading)
    let store = try await makeStore()

    // Delete asks nothing.
    await store.send(.view(.deleteButtonTapped(UUID(-1))))
    await store.finish()
    try await store.state.presets.load()

    var deleted = coolDown
    deleted.deletedAt = now
    deleted.updatedAt = now
    #expect(try row(-1) == deleted)
    #expect(store.state.rows.map(\.name) == ["Reading"])

    await store.send(.view(.recentlyDeletedButtonTapped)) {
      $0.recentlyDeleted = RecentlyDeletedFeature.State(
        presets: FetchAll(Preset.recentlyDeleted, database: self.database),
        locale: self.locale
      )
    }
    try await store.state.recentlyDeleted?.presets.load()
    #expect(store.state.recentlyDeleted?.rows.map(\.name) == ["Cool Down"])
  }

  @Test
  func restorePutsItBack() async throws {
    try seed(
      preset(
        -1,
        "Cool Down",
        climateMode: .cool,
        primaryTemperature: 22.2,
        fanSpeed: .auto,
        oscillates: true,
        deletedAt: created
      ),
      reading
    )
    let store = try await makeRecentlyDeletedStore()
    #expect(store.state.rows.map(\.name) == ["Cool Down"])

    await store.send(.view(.restoreButtonTapped(UUID(-1))))
    await store.finish()
    try await store.state.presets.load()

    var restored = coolDown
    restored.updatedAt = now
    #expect(try row(-1) == restored)
    #expect(store.state.rows == [])
    let manage = try await makeStore()
    #expect(manage.state.rows.map(\.name) == ["Cool Down", "Reading"])
  }

  @Test
  func recentlyDeletedIsNewestFirst() async throws {
    // Water goes in last and Coffee after Juice, so SQLite's own order would differ.
    try seed(
      preset(-4, "Juice", lightsMode: .off, deletedAt: created),
      preset(-1, "Coffee", lightsMode: .on, deletedAt: created),
      preset(-2, "Tea", lightsMode: .on),
      preset(-3, "Water", lightsMode: .off, deletedAt: created.addingTimeInterval(60))
    )
    let store = try await makeRecentlyDeletedStore()

    // The id decides between two deleted at the same time.
    #expect(store.state.rows.map(\.name) == ["Water", "Coffee", "Juice"])
  }

  @Test
  func noPresetShowsTheEmptyState() async throws {
    try seed(preset(-1, "Old", lightsMode: .on, deletedAt: created))
    let store = try await makeStore()

    #expect(store.state.isDataAvailable)
    #expect(store.state.rows == [])
    // Recently Deleted still opens, with the deleted preset.
    await store.send(.view(.recentlyDeletedButtonTapped)) {
      $0.recentlyDeleted = RecentlyDeletedFeature.State(
        presets: FetchAll(Preset.recentlyDeleted, database: self.database),
        locale: self.locale
      )
    }
  }

  @Test
  func recentlyDeletedWithNoneIsEmpty() async throws {
    try seed(reading)
    let store = try await makeRecentlyDeletedStore()

    #expect(store.state.rows == [])
  }

  @Test
  func noDatabaseSaysTheDataIsSafe() async throws {
    // No `\.defaultDatabase`: a read or write of the database would fail the test.
    let store = await makeRootStore(databaseStatus: .unavailable)

    await store.send(.open(.presets)) {
      $0.managePresets = ManagePresetsFeature.State(presets: nil, locale: self.locale)
    }
    #expect(store.state.managePresets?.isDataAvailable == false)
    #expect(store.state.managePresets?.rows == [])

    // Nothing opens Recently Deleted or writes.
    await store.send(.managePresets(.presented(.view(.recentlyDeletedButtonTapped))))
    await store.send(.managePresets(.presented(.view(.deleteButtonTapped(UUID(-1))))))
    await store.send(.managePresets(.presented(.view(.renameButtonTapped(UUID(-1))))))
  }

  @Test
  func theMenuOpensManagePresets() async throws {
    try seed(reading)
    let store = await makeRootStore()
    let downstairs = try InventedHome.zone(ZoneID.downstairs)
    await store.send(.dashboard(.view(.cardTapped(zoneID: ZoneID.downstairs, kind: .lights)))) {
      $0.dashboard?.destination = .cardSheet(
        CardSheetFeature.State(kind: .lights, zone: downstairs, values: [:])
      )
    }

    // "Manage Presets…" closes the card's sheet, because the root's sheet cannot show over it.
    await store.send(.dashboard(.view(.managePresetsButtonTapped)))
    await store.receive(\.dashboard.delegate.managePresets) {
      $0.managePresets = ManagePresetsFeature.State(
        presets: FetchAll(Preset.listed, database: self.database),
        locale: self.locale
      )
    }
    await store.receive(\.dashboard.destination.dismiss) {
      $0.dashboard?.destination = nil
    }
    try await store.state.managePresets?.presets.load()
    #expect(store.state.managePresets?.rows.map(\.name) == ["Reading"])

    // Done closes it.
    await store.send(.managePresets(.presented(.view(.doneButtonTapped))))
    await store.receive(\.managePresets.dismiss) {
      $0.managePresets = nil
    }
  }

  @Test
  func openingManagePresetsEndsTheSheetsEffects() async throws {
    let watches = FakeWatches()
    let store = await makeRootStore()
    store.dependencies.homeKit.watch = watches.watch
    var calls = watches.calls.makeAsyncIterator()
    let downstairs = try InventedHome.zone(ZoneID.downstairs)
    await store.send(.dashboard(.view(.cardTapped(zoneID: ZoneID.downstairs, kind: .lights)))) {
      $0.dashboard?.destination = .cardSheet(
        CardSheetFeature.State(kind: .lights, zone: downstairs, values: [:])
      )
    }
    await store.send(.dashboard(.destination(.presented(.cardSheet(.view(.task))))))
    let sheetWatch = try #require(await calls.next())

    // The link closes the card's sheet through the dashboard, so its watch ends.
    await store.send(.open(.presets)) {
      $0.managePresets = ManagePresetsFeature.State(
        presets: FetchAll(Preset.listed, database: self.database),
        locale: self.locale
      )
    }
    await store.receive(\.dashboard.destination.dismiss) {
      $0.dashboard?.destination = nil
    }

    var ended = sheetWatch.ended.makeAsyncIterator()
    #expect(await ended.next() != nil)
  }

  @Test
  func theMenuOfNoDatabaseOpensNothing() async throws {
    let store = await makeRootStore(databaseStatus: .unavailable)

    await store.send(.dashboard(.view(.managePresetsButtonTapped)))
  }

  @Test
  func managePresetsWaitsForTheFailureAlert() async throws {
    let store = await makeRootStore()
    // A failed apply, as the runner reports it.
    await store.send(
      .applyFinished(zoneID: ZoneID.downstairs, ApplyResult(failed: ["Kitchen - Pantry Light"]))
    ) {
      $0.alert = .accessoriesDidNotChange(names: "Kitchen - Pantry Light")
    }

    await store.send(.open(.presets)) {
      $0.managePresetsWaitsForAlert = true
    }
    await store.send(.alert(.dismiss)) {
      $0.alert = nil
      $0.managePresetsWaitsForAlert = false
      $0.managePresets = ManagePresetsFeature.State(
        presets: FetchAll(Preset.listed, database: self.database),
        locale: self.locale
      )
    }

    // A failure while it is open waits for it to close.
    await store.send(.applyFinished(zoneID: ZoneID.upstairs, ApplyResult(failed: ["Study - Desk Fan"]))) {
      $0.waitingFailures = ApplyResult(failed: ["Study - Desk Fan"])
    }
    await store.send(.managePresets(.dismiss)) {
      $0.managePresets = nil
      $0.waitingFailures = .noFailure
      $0.alert = .accessoriesDidNotChange(names: "Study - Desk Fan")
    }
  }
}
