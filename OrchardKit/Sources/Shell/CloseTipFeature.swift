import AppletKit
import ComposableArchitecture
import Platform
import os

/// The tip that teaches the swipe up that closes an applet, on iPhone and iPad.
///
/// It shows the first ``CloseTipProgress/showings`` times that any applet
/// opens, and never again once the user has closed an applet with the swipe.
/// "Got it" hides it until the next open. The Mac has no swipe, so it never
/// shows there.
@Reducer struct CloseTipFeature {
  @ObservableState struct State: Equatable {
    var isShowing = false
  }

  enum Action: ViewAction {
    case view(View)

    @CasePathable
    enum View: Equatable {
      /// An applet opened on screen: from the launcher, a link, or another applet.
      case appletAppeared
      case gotItTapped
    }
  }

  @Dependency(\.appletLogger) var logger
  @Dependency(\.currentPlatform) var platform
  /// The shell's own suite, not an applet's.
  @Dependency(\.keyValueStore) var shellSettings

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .view(.appletAppeared):
        guard platform != .mac else { return .none }
        var progress = CloseTipProgress.load(from: shellSettings)
        guard progress.isDue else {
          state.isShowing = false
          return .none
        }
        progress.opens += 1
        progress.save(to: shellSettings, logger: logger)
        state.isShowing = true
        return .none

      case .view(.gotItTapped):
        state.isShowing = false
        return .none
      }
    }
  }
}

/// What the close tip keeps between launches, under ``key`` in the shell's
/// suite. One count for all applets.
struct CloseTipProgress: Codable, Equatable, Sendable {
  /// The key in the shell's suite.
  static let key = "closeTip.v1"
  /// How many opens show the tip.
  static let showings = 3

  /// How many opens have shown the tip.
  var opens = 0
  /// Whether the user has closed an applet with the swipe. Then the tip stops for good.
  var hasClosedWithSwipe = false

  /// Whether the next open shows the tip.
  var isDue: Bool { !hasClosedWithSwipe && opens < Self.showings }

  /// The progress in `store`. A value that cannot be read counts as none:
  /// the store moves it aside, so it is kept.
  static func load(from store: KeyValueStore) -> CloseTipProgress {
    store.value(forKey: key, default: CloseTipProgress())
  }

  func save(to store: KeyValueStore, logger: Logger) {
    do {
      try store.set(self, forKey: Self.key)
    } catch {
      logger.error("Could not save the close tip's progress: \(String(describing: error), privacy: .public)")
    }
  }
}
