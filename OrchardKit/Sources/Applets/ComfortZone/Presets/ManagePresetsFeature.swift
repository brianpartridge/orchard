import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import os

/// Manage Presets, a sheet of the root: every preset that is not deleted,
/// with Rename and Delete, and a trash button that opens Recently Deleted.
/// The design is the old app's `ConfigurationsManageSheet.swift`. Nothing
/// here removes a preset for good: Delete sets `deletedAt`.
@Reducer struct ManagePresetsFeature {
  @ObservableState struct State: Equatable {
    /// Recently Deleted, over the list.
    @Presents var recentlyDeleted: RecentlyDeletedFeature.State?
    /// Every preset that is not deleted, in name order. It follows the database.
    ///
    /// A value, not the `@FetchAll` wrapper, which would read every row of
    /// `\.defaultDatabase`, also when the database did not open.
    @ObservationStateIgnored var presets: FetchAll<Preset>
    /// Whether Comfort Zone's database opened. When it did not, the sheet
    /// says that the presets are safe, and nothing reads the file.
    let isDataAvailable: Bool
    /// The locale of the summaries, for the unit of the targets.
    let locale: Locale
    /// The preset that the alert renames. It stays when the alert closes,
    /// because SwiftUI closes an alert before it runs the tapped button's
    /// action, and Save still needs it then. Save clears it. After Cancel
    /// it stays until the next Rename replaces it.
    var renamingID: Preset.ID?
    /// Whether the alert that renames a preset shows.
    var isRenaming = false
    /// The name in the alert.
    var name = ""

    /// Manage Presets.
    ///
    /// - Parameter presets: The presets, such as `FetchAll(Preset.listed)`,
    ///   or `nil` when the database did not open. Then nothing reads the file.
    init(presets: FetchAll<Preset>?, locale: Locale) {
      self.isDataAvailable = presets != nil
      self.presets = presets ?? .readingNothing
      self.locale = locale
    }

    /// The presets, in name order, with their symbols and summaries.
    var rows: [PresetRow] {
      presets.wrappedValue.map { PresetRow($0, locale: locale) }
    }

    /// The name without spaces and line breaks at either end, as it is saved.
    var trimmedName: String {
      name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether Save is on in the alert: the name has more than spaces.
    var canSave: Bool {
      !trimmedName.isEmpty
    }
  }

  enum Action: ViewAction {
    case recentlyDeleted(PresentationAction<RecentlyDeletedFeature.Action>)
    case view(View)

    @CasePathable
    enum View: Equatable {
      /// Delete, a swipe action and in the context menu. It asks nothing,
      /// because Recently Deleted can restore the preset.
      case deleteButtonTapped(Preset.ID)
      /// Done closes Manage Presets.
      case doneButtonTapped
      case nameChanged(String)
      /// The trash button opens Recently Deleted.
      case recentlyDeletedButtonTapped
      /// Rename, a swipe action and in the context menu. The alert asks for
      /// a name, and starts with the one that the preset has.
      case renameButtonTapped(Preset.ID)
      /// The alert showed or closed. Cancel closes it, and renames nothing.
      case renamingChanged(Bool)
      /// Save in the alert.
      case saveTapped
    }
  }

  @Dependency(\.appletLogger) var logger
  @Dependency(\.date.now) var now
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.dismiss) var dismiss

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .recentlyDeleted:
        return .none

      case .view(.deleteButtonTapped(let id)):
        guard state.isDataAvailable else { return .none }
        let now = now
        return .run { [database] _ in
          try await database.write { db in
            try Preset.softDelete(id, now: now, in: db)
          }
        } catch: { [logger] error, _ in
          // Only the domain and the code: a database error's text can hold the name.
          logger.error(
            "Could not delete a preset: \(ComfortZoneSync.logDescription(of: error), privacy: .public)"
          )
        }

      case .view(.doneButtonTapped):
        return .run { [dismiss] _ in
          await dismiss()
        }

      case .view(.nameChanged(let name)):
        state.name = name
        return .none

      case .view(.recentlyDeletedButtonTapped):
        guard state.isDataAvailable else { return .none }
        // Made here, in the store's dependencies, so it reads `\.defaultDatabase`
        // of Comfort Zone's scope.
        state.recentlyDeleted = RecentlyDeletedFeature.State(
          presets: FetchAll(Preset.recentlyDeleted),
          locale: state.locale
        )
        return .none

      case .view(.renameButtonTapped(let id)):
        guard let preset = state.presets.wrappedValue.first(where: { $0.id == id }) else {
          return .none
        }
        state.name = preset.name
        state.renamingID = id
        state.isRenaming = true
        return .none

      case .view(.renamingChanged(let isRenaming)):
        // Only whether the alert shows: Save, which runs after the alert
        // closed, still reads `renamingID`.
        state.isRenaming = isRenaming
        return .none

      case .view(.saveTapped):
        guard let id = state.renamingID, state.canSave else { return .none }
        let name = state.trimmedName
        let now = now
        state.renamingID = nil
        state.isRenaming = false
        return .run { [database] _ in
          try await database.write { db in
            try Preset.rename(id, to: name, now: now, in: db)
          }
        } catch: { [logger] error, _ in
          logger.error(
            "Could not rename a preset: \(ComfortZoneSync.logDescription(of: error), privacy: .public)"
          )
        }
      }
    }
    .ifLet(\.$recentlyDeleted, action: \.recentlyDeleted) {
      RecentlyDeletedFeature()
    }
  }
}
