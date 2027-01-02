import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import SQLiteData
import Testing

@testable import ComfortZoneApplet

/// The star of a zone, and the favorites first. The rules are *Favorites* in
/// `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct FavoriteZonesTests {
  typealias ZoneID = InventedHome.ZoneID

  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let now = Date(timeIntervalSince1970: 1_796_100_000)
  let keyValueStore = comfortZoneKeyValueStore()
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  func favorite(
    _ id: Int,
    home: String = "Willow House",
    zone: String,
    deletedAt: Date? = nil
  ) -> FavoriteZone {
    FavoriteZone(
      id: UUID(id),
      homeName: home,
      zoneName: zone,
      createdAt: created,
      updatedAt: deletedAt ?? created,
      deletedAt: deletedAt
    )
  }

  func seed(_ favorites: FavoriteZone...) throws {
    try database.write { db in
      try FavoriteZone.insert { favorites }.execute(db)
    }
  }

  /// Every row of `favoriteZones`, deleted ones too, by id.
  func allRows() throws -> [FavoriteZone] {
    try database.read { try FavoriteZone.order(by: \.id).fetchAll($0) }
  }

  /// A dashboard of Willow House with the stars of the test's database, at the time ``now``.
  func makeStore(home: Home = InventedHome.home()) async throws -> TestStoreOf<DashboardFeature> {
    let store = TestStore(
      initialState: DashboardFeature.State(
        home: home,
        favorites: FetchAll(FavoriteZone.live, database: database)
      )
    ) {
      DashboardFeature()
    } withDependencies: { [database, keyValueStore, now] in
      $0.date.now = now
      $0.defaultDatabase = database
      $0.keyValueStore = keyValueStore
      $0.uuid = .incrementing
    }
    try await store.state.favorites.load()
    return store
  }

  @Test
  func aStarMakesAZoneComeFirst() async throws {
    let store = try await makeStore()
    #expect(store.state.rows.map(\.name) == ["Downstairs", "Entry", "Garden", "Upstairs"])
    #expect(store.state.rows.map(\.isFavorite) == [false, false, false, false])

    await store.send(.view(.starButtonTapped(zoneID: ZoneID.upstairs)))
    await store.finish()
    try await store.state.favorites.load()

    #expect(store.state.rows.map(\.name) == ["Upstairs", "Downstairs", "Entry", "Garden"])
    #expect(store.state.rows.map(\.isFavorite) == [true, false, false, false])
    #expect(
      try allRows() == [
        FavoriteZone(
          id: UUID(0),
          homeName: "Willow House",
          zoneName: "Upstairs",
          createdAt: now,
          updatedAt: now
        )
      ]
    )

    // A second favorite: the favorites are in name order, then the others.
    await store.send(.view(.starButtonTapped(zoneID: ZoneID.garden)))
    await store.finish()
    try await store.state.favorites.load()

    #expect(store.state.rows.map(\.name) == ["Garden", "Upstairs", "Downstairs", "Entry"])
    #expect(store.state.rows.map(\.isFavorite) == [true, true, false, false])
  }

  @Test
  func removingTheStarPutsItBack() async throws {
    try seed(favorite(1, zone: "Upstairs"))
    let store = try await makeStore()
    #expect(store.state.rows.map(\.name) == ["Upstairs", "Downstairs", "Entry", "Garden"])

    await store.send(.view(.starButtonTapped(zoneID: ZoneID.upstairs)))
    await store.finish()
    try await store.state.favorites.load()

    #expect(store.state.rows.map(\.name) == ["Downstairs", "Entry", "Garden", "Upstairs"])
    #expect(store.state.rows.map(\.isFavorite) == [false, false, false, false])
    // The row stays, with `deletedAt`.
    #expect(try allRows() == [favorite(1, zone: "Upstairs", deletedAt: now)])

    // A star again restores the same row, and adds none.
    await store.send(.view(.starButtonTapped(zoneID: ZoneID.upstairs)))
    await store.finish()
    try await store.state.favorites.load()

    #expect(store.state.rows.first?.name == "Upstairs")
    #expect(
      try allRows() == [
        FavoriteZone(
          id: UUID(1),
          homeName: "Willow House",
          zoneName: "Upstairs",
          createdAt: created,
          updatedAt: now
        )
      ]
    )
  }

  @Test
  func aSecondTapBeforeTheListFollowsRemovesTheStar() async throws {
    let store = try await makeStore()

    // The list in state has not read the first star when the second tap comes.
    await store.send(.view(.starButtonTapped(zoneID: ZoneID.upstairs)))
    await store.finish()
    await store.send(.view(.starButtonTapped(zoneID: ZoneID.upstairs)))
    await store.finish()
    try await store.state.favorites.load()

    #expect(store.state.rows.map(\.isFavorite) == [false, false, false, false])
    #expect(
      try allRows() == [
        FavoriteZone(
          id: UUID(0),
          homeName: "Willow House",
          zoneName: "Upstairs",
          createdAt: now,
          updatedAt: now,
          deletedAt: now
        )
      ]
    )
  }

  @Test
  func aRowThatArrivesLaterStarsTheZone() async throws {
    // The root's dashboard, which lists the stars of `\.defaultDatabase`.
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    } withDependencies: { [database, keyValueStore] in
      $0.defaultDatabase = database
      $0.keyValueStore = keyValueStore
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
    try await store.state.dashboard?.favorites.load()
    #expect(store.state.dashboard?.rows.map(\.isFavorite) == [false, false, false, false])

    // A row that the dashboard did not write, after it opened.
    try seed(favorite(1, zone: "Entry"))
    try await store.state.dashboard?.favorites.load()

    #expect(store.state.dashboard?.rows.map(\.name) == ["Entry", "Downstairs", "Garden", "Upstairs"])
    #expect(store.state.dashboard?.rows.map(\.isFavorite) == [true, false, false, false])
  }

  @Test
  func aFavoriteFromAnotherDeviceComesFirst() async throws {
    let store = try await makeStore()

    // The sync engine inserts a row with a new id, as another device starred
    // the zone. A star of another home's zone with the same name stars nothing here.
    try seed(
      favorite(-20, zone: "Upstairs"),
      favorite(-21, home: "Birch Cottage", zone: "Garden")
    )
    try await store.state.favorites.load()

    #expect(store.state.rows.map(\.name) == ["Upstairs", "Downstairs", "Entry", "Garden"])
    #expect(store.state.rows.map(\.isFavorite) == [true, false, false, false])
  }

  @Test
  func twoRowsAreOneStar() async throws {
    // Two devices starred the garden, and an older row was deleted before.
    try seed(
      favorite(1, zone: "Garden"),
      favorite(2, zone: "Garden"),
      favorite(3, zone: "Garden", deletedAt: created)
    )
    let store = try await makeStore()

    #expect(store.state.rows.map(\.name) == ["Garden", "Downstairs", "Entry", "Upstairs"])
    #expect(store.state.rows.map(\.isFavorite) == [true, false, false, false])

    // Removing the star deletes both live rows, softly.
    await store.send(.view(.starButtonTapped(zoneID: ZoneID.garden)))
    await store.finish()
    try await store.state.favorites.load()

    #expect(store.state.rows.map(\.name) == ["Downstairs", "Entry", "Garden", "Upstairs"])
    #expect(store.state.rows.map(\.isFavorite) == [false, false, false, false])
    #expect(
      try allRows() == [
        favorite(1, zone: "Garden", deletedAt: now),
        favorite(2, zone: "Garden", deletedAt: now),
        favorite(3, zone: "Garden", deletedAt: created),
      ]
    )
  }

  @Test
  func aRenamedZoneLosesItsStar() async throws {
    try seed(favorite(1, zone: "Upstairs"))
    let store = try await makeStore()
    #expect(store.state.rows.first?.name == "Upstairs")

    var renamed = InventedHome.home()
    renamed.zones[1].name = "First Floor"
    await store.send(.homeUpdated(renamed)) {
      $0.home = renamed
      $0.zones = DashboardFeature.State.zones(in: renamed)
    }

    // A favorite names the zone, not its HomeKit id, so the star stays with the old name.
    #expect(store.state.rows.map(\.name) == ["Downstairs", "Entry", "First Floor", "Garden"])
    #expect(store.state.rows.map(\.isFavorite) == [false, false, false, false])
    #expect(try allRows() == [favorite(1, zone: "Upstairs")])
  }

  @Test
  func noDatabaseShowsNoStar() async throws {
    // No `\.defaultDatabase`: a read or a write of the database would fail the test.
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .unavailable)) {
      RootFeature()
    } withDependencies: { [keyValueStore] in
      $0.comfortZoneDatabaseStatus = .unavailable
      $0.keyValueStore = keyValueStore
    }
    let update = HomesUpdate(access: .authorized, homes: [InventedHome.home()])
    await store.send(.homesUpdated(update)) {
      $0.update = update
      $0.chosenHomeID = InventedHome.id
      $0.dashboard = DashboardFeature.State(home: InventedHome.home())
    }

    #expect(store.state.dashboard?.rows.map(\.name) == ["Downstairs", "Entry", "Garden", "Upstairs"])
    #expect(store.state.dashboard?.rows.allSatisfy { $0.isFavorite == nil } == true)

    // A tap on a star that is not there writes nothing.
    await store.send(.dashboard(.view(.starButtonTapped(zoneID: ZoneID.upstairs))))
  }
}
