import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import CounterApplet

@MainActor
@Suite
struct CounterEditTests: CounterScreenTests {
  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let now = Date(timeIntervalSince1970: 1_796_200_000)
  let database: DatabaseQueue
  let reports = LockIsolated(0)

  init() throws {
    database = try migratedDatabase()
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
    await store.send(.edit(.presented(.view(.saveButtonTapped)))) {
      $0.edit?.isSaving = true
    }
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
    await store.send(.edit(.presented(.view(.saveButtonTapped)))) {
      $0.edit?.isSaving = true
    }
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
    await store.send(.edit(.presented(.view(.saveButtonTapped)))) {
      $0.edit?.isSaving = true
    }
    await store.receive(\.edit.dismiss) {
      $0.edit = nil
    }

    #expect(try all() == [Counter(id: UUID(0), title: "Coffee", position: 1, createdAt: now, updatedAt: now)])
  }

  @Test
  func aSecondTapOnSaveAddsNothing() async throws {
    let store = makeStore()

    await store.send(.view(.addButtonTapped)) {
      $0.edit = EditFeature.State()
    }
    await store.send(.edit(.presented(.view(.titleChanged("Coffee"))))) {
      $0.edit?.title = "Coffee"
    }
    await store.send(.edit(.presented(.view(.saveButtonTapped)))) {
      $0.edit?.isSaving = true
    }
    #expect(store.state.edit?.canSave == false)
    await store.send(.edit(.presented(.view(.saveButtonTapped))))
    await store.receive(\.edit.dismiss) {
      $0.edit = nil
    }

    #expect(try all() == [Counter(id: UUID(0), title: "Coffee", position: 1, createdAt: now, updatedAt: now)])
  }

  @Test
  func aFailedSaveKeepsTheSheetOpen() async throws {
    let url = try temporaryFolder().appending(component: CounterDatabase.path)
    let writable = try DatabaseQueue(
      path: url.path(percentEncoded: false),
      configuration: CounterDatabase.configuration
    )
    try CounterMigrations.migrator.migrate(writable)
    try writable.close()
    var readOnly = CounterDatabase.configuration
    readOnly.readonly = true
    let file = try DatabaseQueue(path: url.path(percentEncoded: false), configuration: readOnly)
    let store = withDependencies {
      $0.defaultDatabase = file
    } operation: {
      TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
        RootFeature()
      } withDependencies: { [file, now] in
        $0.defaultDatabase = file
        $0.uuid = .incrementing
        $0.date.now = now
      }
    }

    await store.send(.view(.addButtonTapped)) {
      $0.edit = EditFeature.State()
    }
    await store.send(.edit(.presented(.view(.titleChanged("Coffee"))))) {
      $0.edit?.title = "Coffee"
    }
    await store.send(.edit(.presented(.view(.saveButtonTapped)))) {
      $0.edit?.isSaving = true
    }
    await store.receive(\.edit.presented.saveFailed) {
      $0.edit?.isSaving = false
    }

    #expect(store.state.edit?.canSave == true)
    #expect(try await file.read { try Counter.fetchAll($0) } == [])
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
