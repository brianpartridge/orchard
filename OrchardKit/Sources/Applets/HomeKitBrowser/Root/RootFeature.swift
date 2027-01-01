import AppletKit
import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import os

/// The root of HomeKit Browser. It follows HomeKit's homes while it is on
/// screen, shows Loading, No access or No homes, and opens the chosen home.
@Reducer struct RootFeature {
  /// What the root shows. The first case that matches wins.
  enum Content: Equatable, Sendable {
    /// HomeKit has not answered yet.
    case loading
    /// Orchard may not read the user's Home data.
    case noAccess
    /// Orchard may read the Home data, and there is no home.
    case noHomes
    /// The chosen home.
    case browser(Home)
  }

  @ObservableState struct State: Equatable {
    /// The newest update from HomeKit. `nil` until HomeKit first answers.
    var update: HomesUpdate?
    /// The id of the home on screen. It follows ``HomeSelection/chosenHomeID(in:current:lastUsed:)``.
    var chosenHomeID: UUID?
    /// The tree of the chosen home, or `nil` when no home is chosen.
    var browser: BrowserFeature.State?

    init(update: HomesUpdate? = nil, chosenHomeID: UUID? = nil) {
      self.update = update
      self.chosenHomeID = chosenHomeID
      showChosenHome()
    }

    /// The homes of the newest update, in HomeKit's order.
    var homes: [Home] {
      update?.homes ?? []
    }

    var content: Content {
      guard let update else { return .loading }
      guard update.access == .authorized else { return .noAccess }
      guard let browser else { return .noHomes }
      return .browser(browser.home)
    }

    /// Keeps ``browser`` on the chosen home. A new version of the same home
    /// keeps the selection while its item exists. Another home starts afresh.
    mutating func showChosenHome() {
      guard let home = homes.first(where: { $0.id == chosenHomeID }) else {
        browser = nil
        return
      }
      if browser?.home.id == home.id {
        browser?.show(home)
      } else {
        browser = BrowserFeature.State(home: home)
      }
    }
  }

  enum Action: ViewAction {
    case browser(BrowserFeature.Action)
    /// HomeKit gave the homes again.
    case homesUpdated(HomesUpdate)
    /// A link opened HomeKit Browser at `route`.
    case open(HomeKitBrowserRoute)
    case view(View)

    @CasePathable
    enum View {
      /// The user chose a home in the home menu.
      case homeChosen(UUID?)
      case openSettingsButtonTapped
      /// The root appeared. The effect lasts until it goes.
      case task
    }
  }

  enum CancelID {
    /// The reading of HomeKit's homes.
    case homes
  }

  @Dependency(\.appletContext) var appletContext
  @Dependency(\.appletLogger) var logger
  @Dependency(\.homeKit) var homeKit
  @Dependency(\.keyValueStore) var keyValueStore

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .browser:
        return .none

      case .homesUpdated(let update):
        let before = state.browser.map { (id: $0.id, watched: $0.detailsWatchIDs) }
        state.update = update
        let chosen = HomeSelection.chosenHomeID(
          in: update.homes,
          current: state.chosenHomeID,
          lastUsed: { keyValueStore.value(forKey: HomeSelection.key, default: HomeSelection?.none)?.homeID }
        )
        choose(chosen, in: &state)
        state.showChosenHome()
        // Another home cancels the old watches through `ifLet`. A new version
        // of the same home tells the browser when its details watch changes.
        guard
          let before, let browser = state.browser, browser.id == before.id,
          browser.detailsWatchIDs != before.watched
        else { return .none }
        return .send(.browser(.detailsWatchChanged))

      case .open(.root):
        // The root link keeps what is open, such as a snapshot and the selection.
        return .none

      case .view(.homeChosen(let id)):
        guard let id, state.homes.contains(where: { $0.id == id }) else { return .none }
        choose(id, in: &state)
        state.showChosenHome()
        return .none

      case .view(.openSettingsButtonTapped):
        return .run { [appletContext] _ in
          await appletContext.openAppSettings()
        }

      case .view(.task):
        return .run { [homeKit] send in
          for await update in homeKit.homes() {
            await send(.homesUpdated(update))
          }
        }
        .cancellable(id: CancelID.homes, cancelInFlight: true)
      }
    }
    .ifLet(\.browser, action: \.browser) {
      BrowserFeature()
    }
  }

  /// Shows the home `id`, and saves it as `selection.v1` when it changed.
  /// No home saves nothing, so the last used home opens when one comes back.
  ///
  /// The save is a fast write to the applet's own suite. It runs here, not in
  /// an effect, so two quick choices are saved in the order that they happened.
  private func choose(_ id: UUID?, in state: inout State) {
    guard id != state.chosenHomeID else { return }
    state.chosenHomeID = id
    guard let id else { return }
    do {
      try keyValueStore.set(HomeSelection(homeID: id), forKey: HomeSelection.key)
    } catch {
      logger.error("Could not save the chosen home: \(String(describing: error), privacy: .public)")
    }
  }
}
