import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import os

/// Recently Deleted, in Manage Presets: every deleted preset, the newest
/// deletion first, each with Restore. The design is Counter's Recently
/// Deleted. Nothing here removes a preset for good.
@Reducer struct RecentlyDeletedFeature {
  @ObservableState struct State: Equatable {
    /// Every deleted preset, the newest deletion first, such as
    /// `FetchAll(Preset.recentlyDeleted)`. It follows the database.
    @ObservationStateIgnored var presets: FetchAll<Preset>
    /// The locale of the summaries, for the unit of the targets.
    let locale: Locale

    /// The deleted presets, the newest deletion first, with their symbols and summaries.
    var rows: [PresetRow] {
      presets.wrappedValue.map { PresetRow($0, locale: locale) }
    }
  }

  enum Action: ViewAction {
    case view(View)

    @CasePathable
    enum View: Equatable {
      /// Restore puts the preset back in Manage Presets and the presets menus,
      /// with its settings.
      case restoreButtonTapped(Preset.ID)
    }
  }

  @Dependency(\.appletLogger) var logger
  @Dependency(\.date.now) var now
  @Dependency(\.defaultDatabase) var database

  var body: some Reducer<State, Action> {
    Reduce { _, action in
      switch action {
      case .view(.restoreButtonTapped(let id)):
        let now = now
        return .run { [database] _ in
          try await database.write { db in
            try Preset.restore(id, now: now, in: db)
          }
        } catch: { [logger] error, _ in
          // Only the domain and the code: a database error's text can hold the name.
          logger.error(
            "Could not restore a preset: \(ComfortZoneSync.logDescription(of: error), privacy: .public)"
          )
        }
      }
    }
  }
}
