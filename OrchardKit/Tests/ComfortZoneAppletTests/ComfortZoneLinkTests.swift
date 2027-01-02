import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import SQLiteData
import Testing
import URLRouting

@testable import ComfortZoneApplet

/// What each `orchard://comfortzone` link opens. `\.homeKitWriter` is never
/// overridden here, so a write to the home fails the test.
@MainActor
@Suite
struct ComfortZoneLinkTests {
  let locale = Locale(identifier: "en_US")
  let keyValueStore = comfortZoneKeyValueStore()
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  func makeStore() -> TestStoreOf<RootFeature> {
    TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    } withDependencies: { [database, keyValueStore, locale] in
      $0.defaultDatabase = database
      $0.keyValueStore = keyValueStore
      $0.locale = locale
    }
  }

  var managePresets: ManagePresetsFeature.State {
    ManagePresetsFeature.State(presets: FetchAll(Preset.listed, database: database), locale: locale)
  }

  @Test
  func thePresetsLinkOpensManagePresets() async throws {
    let store = makeStore()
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

    await store.send(.open(.presets)) {
      $0.managePresets = self.managePresets
    }
    // A second link keeps it as it is.
    await store.send(.open(.presets))
  }

  @Test
  func thePresetsLinkWorksWithNoAccess() async throws {
    let store = makeStore()

    // While HomeKit has not answered, the root is Loading.
    await store.send(.open(.presets)) {
      $0.managePresets = self.managePresets
    }
    await store.send(.managePresets(.dismiss)) {
      $0.managePresets = nil
    }

    let update = HomesUpdate(access: .denied, homes: [])
    await store.send(.homesUpdated(update)) {
      $0.update = update
    }
    #expect(store.state.content == .noAccess)
    await store.send(.open(.presets)) {
      $0.managePresets = self.managePresets
    }
  }

  @Test
  func noLinkWritesToTheHome() async throws {
    let store = makeStore()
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

    await store.send(.open(.root))
    await store.send(.open(.presets)) {
      $0.managePresets = self.managePresets
    }
    await store.finish()
  }

  @Test
  func theSessionOpensThePresetsLink() {
    // With no database, so Manage Presets reads no file.
    let session = withDependencies { [locale] in
      $0.comfortZoneDatabaseStatus = .unavailable
      $0.locale = locale
    } operation: {
      ComfortZoneApplet.makeSession()
    }

    #expect(session.open(URLRequestData(path: "presets")))
  }
}
