import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import os

/// The sheet that adds a counter, or renames one. Save is off while the title
/// has no character other than spaces.
@Reducer struct EditFeature {
  @ObservableState struct State: Equatable {
    /// The counter to rename. `nil` adds a new counter.
    var counterID: Counter.ID?
    var title = ""
    /// Whether a save is running. Save is off meanwhile, so a second tap adds nothing.
    var isSaving = false

    /// The sheet for a new counter, with an empty title.
    init() {}

    /// The sheet that renames `counter`, with its title filled in.
    init(renaming counter: Counter) {
      counterID = counter.id
      title = counter.title
    }

    /// The title without spaces or new lines at either end, as it is saved.
    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var canSave: Bool { !trimmedTitle.isEmpty && !isSaving }
  }

  enum Action: ViewAction {
    /// The write failed. The sheet stays open, and Save is on again.
    case saveFailed
    case view(View)

    @CasePathable
    enum View: Equatable {
      case cancelButtonTapped
      case saveButtonTapped
      case titleChanged(String)
    }
  }

  @Dependency(\.appletLogger) var logger
  @Dependency(\.date.now) var now
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.dismiss) var dismiss
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .saveFailed:
        state.isSaving = false
        return .none

      case .view(.cancelButtonTapped):
        return .run { [dismiss] _ in await dismiss() }

      case .view(.saveButtonTapped):
        guard state.canSave else { return .none }
        state.isSaving = true
        return save(state)

      case .view(.titleChanged(let title)):
        state.title = title
        return .none
      }
    }
  }

  /// Adds or renames the counter in one transaction, then closes the sheet.
  /// When the write fails, the sheet stays open with the title, and Save is on again.
  private func save(_ state: State) -> Effect<Action> {
    let title = state.trimmedTitle
    let now = now
    let write: @Sendable (Database) throws -> Void
    if let id = state.counterID {
      write = { db in try Counter.rename(id, to: title, now: now, in: db) }
    } else {
      let id = uuid()
      write = { db in try Counter.add(id: id, title: title, now: now, in: db) }
    }
    return .run { [database, dismiss] _ in
      try await database.write(write)
      await dismiss()
    } catch: { [logger] error, send in
      logger.error("Could not save a counter: \(String(describing: error), privacy: .public)")
      await send(.saveFailed)
    }
  }
}
