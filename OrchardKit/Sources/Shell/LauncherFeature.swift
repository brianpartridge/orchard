import AppletKit
import ComposableArchitecture
import Platform
import SwiftUI
import os

/// The first screen: a tile for every visible applet that this platform shows.
///
/// Pinned applets come first, then the others. Inside each group, the most
/// recently opened comes first, and an applet that never opened comes last, in
/// the registry's order. The order is kept in the shell's suite, so it
/// survives a relaunch.
@Reducer struct LauncherFeature {
  @ObservableState struct State: Equatable {
    /// Every applet that this platform shows, in the registry's order.
    var applets: [Tile] = []
    var order = LauncherOrder()
    /// Each applet's own badge count, by raw id. The app sets it.
    var badgeCounts: [String: Int] = [:]
    @Presents var settings: SettingsFeature.State?

    /// The tiles in the launcher's order.
    var tiles: [Tile] {
      let pinned = Set(order.pinned)
      let recency = Dictionary(
        order.recent.enumerated().map { ($0.element, $0.offset) },
        uniquingKeysWith: { first, _ in first }
      )
      return applets.enumerated()
        .sorted { lhs, rhs in
          let lhsKey = sortKey(lhs.element, at: lhs.offset, pinned: pinned, recency: recency)
          let rhsKey = sortKey(rhs.element, at: rhs.offset, pinned: pinned, recency: recency)
          return lhsKey < rhsKey
        }
        .map(\.element)
    }

    func isPinned(_ id: AppletID) -> Bool {
      order.pinned.contains(id.rawValue)
    }

    /// The count on the tile of the applet `id`: its own, never the sum.
    func badgeCount(for id: AppletID) -> Int {
      badgeCounts[id.rawValue, default: 0]
    }

    /// Pinned first, then by recency, then by the registry's order.
    private func sortKey(
      _ tile: Tile,
      at index: Int,
      pinned: Set<String>,
      recency: [String: Int]
    ) -> (Int, Int, Int) {
      (
        pinned.contains(tile.id.rawValue) ? 0 : 1,
        recency[tile.id.rawValue] ?? Int.max,
        index
      )
    }
  }

  enum Action: ViewAction {
    case appletsLoaded([Tile])
    case delegate(Delegate)
    case settings(PresentationAction<SettingsFeature.Action>)
    case view(View)

    @CasePathable
    enum Delegate: Equatable {
      /// The user chose this applet. The parent opens it.
      case open(AppletID)
    }

    @CasePathable
    enum View: Equatable {
      case task
      case tileTapped(AppletID)
      case pinTapped(AppletID)
      case settingsButtonTapped
      case unpinTapped(AppletID)
    }
  }

  /// The key of ``LauncherOrder`` in the shell's suite.
  static let orderKey = "launcher.v1"

  @Dependency(\.appletHost) var host
  @Dependency(\.appletLogger) var logger
  @Dependency(\.currentPlatform) var platform
  /// The shell's own suite, not an applet's.
  @Dependency(\.keyValueStore) var shellSettings

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .appletsLoaded(let applets):
        state.applets = applets
        return .none

      case .delegate, .settings:
        return .none

      case .view(.task):
        state.order = shellSettings.value(forKey: Self.orderKey, default: LauncherOrder())
        return .run { [host, platform] send in
          let manifests = await host.manifests
          // A hidden applet keeps its links, but has no tile.
          let shown = manifests.filter { $0.visibility == .visible && $0.platforms.contains(platform) }
          await send(.appletsLoaded(shown.map(Tile.init)))
        }

      case .view(.tileTapped(let id)):
        state.order.recent.removeAll { $0 == id.rawValue }
        state.order.recent.insert(id.rawValue, at: 0)
        save(state.order)
        return .send(.delegate(.open(id)))

      case .view(.pinTapped(let id)):
        guard !state.isPinned(id) else { return .none }
        state.order.pinned.append(id.rawValue)
        save(state.order)
        return .none

      case .view(.settingsButtonTapped):
        state.settings = SettingsFeature.State()
        return .none

      case .view(.unpinTapped(let id)):
        state.order.pinned.removeAll { $0 == id.rawValue }
        save(state.order)
        return .none
      }
    }
    .ifLet(\.$settings, action: \.settings) {
      SettingsFeature()
    }
  }

  /// Saves `order` at once, in the reducer, so that two quick changes are
  /// saved in the order they happened.
  private func save(_ order: LauncherOrder) {
    do {
      try shellSettings.set(order, forKey: Self.orderKey)
    } catch {
      logger.error("Could not save the launcher's order: \(String(describing: error), privacy: .public)")
    }
  }
}

/// What the launcher keeps between launches, under `launcher.v1` in the
/// shell's suite. It keeps raw ids, so an applet that this build does not have
/// keeps its place for a build that has it again.
struct LauncherOrder: Codable, Equatable, Sendable {
  /// In the order they were pinned.
  var pinned: [String] = []
  /// The most recently opened first.
  var recent: [String] = []
}

/// What a tile shows of an applet.
struct Tile: Equatable, Identifiable, Sendable {
  var id: AppletID
  var displayName: LocalizedStringResource
  var symbol: String
  var tint: Color

  init(_ manifest: AppletManifest) {
    id = manifest.id
    displayName = manifest.displayName
    symbol = manifest.symbol
    tint = manifest.tint
  }
}
