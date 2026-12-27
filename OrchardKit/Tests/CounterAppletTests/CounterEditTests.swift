import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import CounterApplet

@MainActor
@Suite
struct CounterEditTests {
  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let now = Date(timeIntervalSince1970: 1_796_200_000)
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  func seed(_ counters: Counter...) throws {
    try database.write { db in
      try Counter.insert { counters }.execute(db)
    }
  }

  func counter(_ id: Int, _ title: String, count: Int = 0, position: Double) -> Counter {
    Counter(
      id: UUID(id),
      title: title,
      count: count,
      position: position,
      createdAt: created,
      updatedAt: created
    )
  }

  func makeStore() -> TestStoreOf<RootFeature> {
    withDependencies {
      $0.defaultDatabase = database
    } operation: {
      TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
        RootFeature()
      } withDependencies: { [database, now] in
        $0.defaultDatabase = database
        $0.uuid = .incrementing
        $0.date.now = now
      }
    }
  }

  func all() throws -> [Counter] {
    try database.read { try Counter.order(by: \.position).fetchAll($0) }
  }

  @Test
  func addsACounterAtTheEnd() async throws {
    try seed(counter(-1, "Tea", count: 3, position: 1))
    let store = makeStore()

    await store.send(.view(.addButtonTapped)) {
      $0.edit = EditFeature.State()
    }
    await store.send(.edit(.presented(.view(.titleChanged("Coffee"))))) {
      $0.edit?.title = "Coffee"
    }
    await store.send(.edit(.presented(.view(.saveButtonTapped))))
    await store.receive(\.edit.dismiss) {
      $0.edit = nil
    }

    #expect(
      try all() == [
        counter(-1, "Tea", count: 3, position: 1),
        Counter(id: UUID(0), title: "Coffee", position: 2, createdAt: now, updatedAt: now),
      ]
    )
  }

  @Test
  func renameKeepsTheCount() async throws {
    try seed(
      counter(-1, "Coffee", count: 4, position: 1),
      counter(-2, "Tea", count: 7, position: 2)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.titleTapped(UUID(-1)))) {
      $0.edit = EditFeature.State(renaming: counter(-1, "Coffee", count: 4, position: 1))
    }
    await store.send(.edit(.presented(.view(.titleChanged("Espresso"))))) {
      $0.edit?.title = "Espresso"
    }
    await store.send(.edit(.presented(.view(.saveButtonTapped))))
    await store.receive(\.edit.dismiss) {
      $0.edit = nil
    }

    var espresso = counter(-1, "Espresso", count: 4, position: 1)
    espresso.updatedAt = now
    #expect(try all() == [espresso, counter(-2, "Tea", count: 7, position: 2)])
  }

  @Test
  func anEmptyTitleCannotBeSaved() async throws {
    let store = makeStore()

    await store.send(.view(.addButtonTapped)) {
      $0.edit = EditFeature.State()
    }
    #expect(store.state.edit?.canSave == false)
    await store.send(.edit(.presented(.view(.titleChanged("   "))))) {
      $0.edit?.title = "   "
    }
    #expect(store.state.edit?.canSave == false)

    await store.send(.edit(.presented(.view(.saveButtonTapped))))

    #expect(try all() == [])
  }

  @Test
  func theTitleIsSavedWithoutOuterSpaces() async throws {
    let store = makeStore()

    await store.send(.view(.addButtonTapped)) {
      $0.edit = EditFeature.State()
    }
    await store.send(.edit(.presented(.view(.titleChanged("  Coffee  "))))) {
      $0.edit?.title = "  Coffee  "
    }
    #expect(store.state.edit?.canSave == true)
    await store.send(.edit(.presented(.view(.saveButtonTapped))))
    await store.receive(\.edit.dismiss) {
      $0.edit = nil
    }

    #expect(try all() == [Counter(id: UUID(0), title: "Coffee", position: 1, createdAt: now, updatedAt: now)])
  }

  @Test
  func cancelChangesNothing() async throws {
    try seed(counter(-1, "Coffee", count: 4, position: 1))
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.titleTapped(UUID(-1)))) {
      $0.edit = EditFeature.State(renaming: counter(-1, "Coffee", count: 4, position: 1))
    }
    await store.send(.edit(.presented(.view(.titleChanged("Espresso"))))) {
      $0.edit?.title = "Espresso"
    }
    await store.send(.edit(.presented(.view(.cancelButtonTapped))))
    await store.receive(\.edit.dismiss) {
      $0.edit = nil
    }

    #expect(try all() == [counter(-1, "Coffee", count: 4, position: 1)])
  }

  @Test
  func theRenameSheetStartsWithTheOldTitle() {
    let state = EditFeature.State(renaming: counter(-1, "Coffee", count: 4, position: 1))

    #expect(state.counterID == UUID(-1))
    #expect(state.title == "Coffee")
    #expect(state.canSave)
  }
}
