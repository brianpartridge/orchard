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
    /// The snapshot that shows in place of the live tree, or `nil`.
    var snapshot: OpenSnapshot?
    /// The snapshot that waits in the save sheet, or `nil`.
    var export: SnapshotExport?
    /// Whether the picker of a snapshot file shows.
    var isPickingSnapshot = false
    @Presents var alert: AlertState<Action.Alert>?

    init(update: HomesUpdate? = nil, chosenHomeID: UUID? = nil) {
      self.update = update
      self.chosenHomeID = chosenHomeID
      showChosenHome()
    }

    /// The tree of the open snapshot. Setting `nil` closes the snapshot.
    var snapshotBrowser: BrowserFeature.State? {
      get { snapshot?.browser }
      set {
        if let newValue {
          snapshot?.browser = newValue
        } else {
          snapshot = nil
        }
      }
    }

    /// Whether the save sheet shows.
    var isExporting: Bool { export != nil }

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

  /// A snapshot on screen, with the name of its file for the banner.
  struct OpenSnapshot: Equatable {
    var fileName: String
    var browser: BrowserFeature.State
  }

  enum Action: ViewAction {
    case alert(PresentationAction<Alert>)
    case browser(BrowserFeature.Action)
    /// HomeKit gave the homes again.
    case homesUpdated(HomesUpdate)
    /// A link opened HomeKit Browser at `route`.
    case open(HomeKitBrowserRoute)
    case snapshot(BrowserFeature.Action)
    /// The picked file was read. It opens when it is a snapshot.
    case snapshotRead(Data, fileName: String)
    /// The picked file could not be read.
    case snapshotReadFailed
    case view(View)

    /// The alerts of a snapshot have only OK.
    enum Alert: Equatable {}

    @CasePathable
    enum View {
      /// The save sheet saved the snapshot where the user picked, or failed.
      /// A cancel is a failure with `CocoaError.userCancelled`.
      case exportFinished(Result<URL, any Error>)
      /// The save sheet showed or went away.
      case exportSheetPresented(Bool)
      /// The user tapped Export Snapshot… in the Snapshot menu.
      case exportSnapshotButtonTapped
      /// The user chose a home in the home menu.
      case homeChosen(UUID?)
      /// The user tapped Open Snapshot… in the Snapshot menu.
      case openSnapshotButtonTapped
      case openSettingsButtonTapped
      /// The user tapped Return to Live in the banner of a snapshot.
      case returnToLiveButtonTapped
      /// The picker of a snapshot file went away with no file.
      case snapshotPickCancelled
      /// The picker of a snapshot file could not give the file.
      case snapshotPickFailed
      /// The user picked files. The picker gives one, and only the first opens.
      case snapshotPicked([URL])
      /// The picker of a snapshot file showed or went away.
      case snapshotPickerPresented(Bool)
      /// The root appeared. The effect lasts until it goes.
      case task
    }
  }

  enum CancelID {
    /// The reading of HomeKit's homes.
    case homes
    /// The reading of a picked snapshot file. A new pick replaces it.
    case snapshotRead
  }

  @Dependency(\.appletContext) var appletContext
  @Dependency(\.appletLogger) var logger
  @Dependency(\.date.now) var now
  @Dependency(\.homeKit) var homeKit
  @Dependency(\.keyValueStore) var keyValueStore
  @Dependency(\.snapshotFiles) var snapshotFiles
  @Dependency(\.timeZone) var timeZone

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .alert, .browser, .snapshot:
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

      case .snapshotRead(let data, let fileName):
        let home: Home
        do throws(SnapshotError) {
          home = try SnapshotConversion.home(from: data)
        } catch {
          logger.error("A picked file is not a snapshot.")
          state.alert = .couldNotOpen(error)
          return .none
        }
        state.snapshot = OpenSnapshot(
          fileName: fileName,
          browser: BrowserFeature.State(home: home, isLive: false)
        )
        // Return to Live shows the live tree with no selection and no search,
        // and nothing under the snapshot watches its details meanwhile.
        guard var browser = state.browser else { return .none }
        let watched = browser.detailsWatchIDs
        browser.clearSelectionAndSearch()
        state.browser = browser
        return watched.isEmpty ? .none : .send(.browser(.detailsWatchChanged))

      case .snapshotReadFailed:
        state.alert = .couldNotOpen(.unreadable)
        return .none

      case .view(.exportFinished(.success)):
        state.export = nil
        return .none

      case .view(.exportFinished(.failure(let error))):
        state.export = nil
        if let error = error as? CocoaError, error.code == .userCancelled {
          return .none
        }
        // The error's text can name the path, which can have a name.
        let error = error as NSError
        logger.error("Could not save a snapshot: \(error.domain, privacy: .public) \(error.code)")
        state.alert = .couldNotExport
        return .none

      case .view(.exportSheetPresented(let isPresented)):
        if !isPresented {
          state.export = nil
        }
        return .none

      case .view(.exportSnapshotButtonTapped):
        // Export always saves the live home, also while a snapshot is open.
        guard let browser = state.browser else { return .none }
        // Read the date once, so the file name and `capturedAt` agree.
        let date = now
        let snapshot = SnapshotConversion.snapshot(
          of: browser.home,
          values: browser.values,
          capturedAt: date,
          appVersion: snapshotFiles.appVersion()
        )
        do {
          let data = try HomeKitSnapshotEncoding.encoder.encode(snapshot)
          state.export = SnapshotExport(
            fileName: SnapshotConversion.fileName(
              homeName: browser.home.name,
              date: date,
              timeZone: timeZone
            ),
            document: SnapshotDocument(data: data)
          )
        } catch {
          logger.error("Could not encode a snapshot.")
          state.alert = .couldNotExport
        }
        return .none

      case .view(.homeChosen(let id)):
        guard let id, state.homes.contains(where: { $0.id == id }) else { return .none }
        choose(id, in: &state)
        state.showChosenHome()
        return .none

      case .view(.openSnapshotButtonTapped):
        state.isPickingSnapshot = true
        return .none

      case .view(.openSettingsButtonTapped):
        return .run { [appletContext] _ in
          await appletContext.openAppSettings()
        }

      case .view(.returnToLiveButtonTapped):
        state.snapshot = nil
        return .none

      case .view(.snapshotPickCancelled):
        state.isPickingSnapshot = false
        return .none

      case .view(.snapshotPickFailed):
        state.isPickingSnapshot = false
        logger.error("The picker could not give a snapshot file.")
        state.alert = .couldNotOpen(.unreadable)
        return .none

      case .view(.snapshotPicked(let urls)):
        state.isPickingSnapshot = false
        guard let url = urls.first else { return .none }
        return .run { [snapshotFiles, logger] send in
          do {
            let data = try await snapshotFiles.read(url)
            await send(.snapshotRead(data, fileName: url.lastPathComponent))
          } catch {
            // The error's text can name the path, which can have a name.
            let error = error as NSError
            logger.error("Could not read a snapshot file: \(error.domain, privacy: .public) \(error.code)")
            await send(.snapshotReadFailed)
          }
        }
        .cancellable(id: CancelID.snapshotRead, cancelInFlight: true)

      case .view(.snapshotPickerPresented(let isPresented)):
        state.isPickingSnapshot = isPresented
        return .none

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
    .ifLet(\.snapshotBrowser, action: \.snapshot) {
      BrowserFeature()
    }
    .ifLet(\.$alert, action: \.alert)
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
