import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: AppFeature.self)
struct AppView: View {
  let store: StoreOf<AppFeature>
  /// Keeps the root view of the open applet. The store's own host.
  let host: AppletHost

  var body: some View {
    LauncherView(store: store.scope(\.launcher, action: \.launcher))
      // The launcher stays behind the applet, so the swipe can show it.
      .fullScreen(item: store.openApplet) { applet in
        AppletScreen(
          store: store,
          root: host.view(for: applet.id),
          name: host.displayName(for: applet.id)
        )
        .task(id: applet.id) {
          store.scope(\.closeTip, action: \.closeTip).send(.view(.appletAppeared))
        }
      }
      .unrecognizedLinkBanner(isPresented: store.isShowingUnrecognizedLink)
      .onOpenURL { url in
        send(.openURL(url))
      }
      .task { await send(.task).finish() }
  }
}

extension View {
  /// The "Link not recognized" banner. It never takes a tap.
  fileprivate func unrecognizedLinkBanner(isPresented: Bool) -> some View {
    banner(
      isPresented: isPresented,
      message: Text(
        "Link not recognized",
        bundle: .module,
        comment: "Banner when Orchard cannot follow an orchard:// link, or cannot find what it names."
      )
    )
  }
}

/// An open applet, with the whole screen. The shell draws nothing over it at
/// rest. On iPhone and iPad, a swipe up from the bottom edge shrinks it into a
/// card over the launcher, and past the threshold letting go closes it. On the
/// Mac, the title bar has a button that closes it. Esc and VoiceOver close it
/// everywhere.
@ViewAction(for: AppFeature.self)
private struct AppletScreen: View {
  let store: StoreOf<AppFeature>
  let root: AnyView?
  /// The name of the applet, for the label of each way to close it.
  let name: String

  @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
  /// The safe area around the applet, so the card also holds the status bar.
  @State private var safeArea = EdgeInsets()

  var body: some View {
    root
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(.background)
      .onGeometryChange(for: EdgeInsets.self) {
        $0.safeAreaInsets
      } action: {
        safeArea = $0
      }
      // The same modifiers at rest and as a card, so the applet's views keep their state.
      .clipShape(Card(isCard: store.closeSwipe != nil, safeArea: safeArea))
      .scaleEffect(cardScale, anchor: .bottom)
      .offset(y: -max(store.closeSwipe?.distance ?? 0, 0))
      .overlay(alignment: .bottom) {
        if store.closeTip.isShowing {
          CloseTip(store: store.scope(\.closeTip, action: \.closeTip), name: name)
        }
      }
      .overlay(alignment: .bottom) {
        if let swipe = store.closeSwipe {
          swipeLabel(isPastThreshold: swipe.isPastThreshold)
        }
      }
      .sensoryFeedback(.impact, trigger: store.closeSwipe?.isPastThreshold ?? false) { _, isPast in isPast }
      .background { escapeKey }
      .accessibilityElement(children: .contain)
      // The two-finger scrub, when no screen or sheet of the applet uses it first.
      .accessibilityAction(.escape) { send(.closeCommand) }
      .accessibilityAction(named: closeLabel) { send(.closeCommand) }
      .modifier(PlatformClose(store: store, name: name, isVoiceOverOn: isVoiceOverOn))
  }

  /// The card shrinks as the finger goes up, down to half its size.
  private var cardScale: CGFloat {
    1 - 0.5 * (store.closeSwipe?.progress ?? 0)
  }

  private var closeLabel: Text {
    Text(
      "Close \(name)",
      bundle: .module,
      comment:
        "The File menu item and the Mac's title bar button that close the open applet. The argument is the applet's name."
    )
  }

  private func swipeLabel(isPastThreshold: Bool) -> some View {
    Group {
      if isPastThreshold {
        Text(
          "Let go to close \(name)",
          bundle: .module,
          comment:
            "Over the launcher, while the swipe up has passed the threshold. The argument is the applet's name."
        )
      } else {
        Text(
          "Keep swiping to close",
          bundle: .module,
          comment: "Over the launcher, while the swipe up has not reached the threshold."
        )
      }
    }
    .font(.headline)
    .padding(.horizontal, Spacing.large)
    .padding(.vertical, Spacing.small)
    .background(.regularMaterial, in: .capsule)
    .padding(.bottom, Spacing.large)
    .allowsHitTesting(false)
  }

  /// Esc closes the applet, from any keyboard. It is not drawn. A sheet of the
  /// applet takes Esc first.
  private var escapeKey: some View {
    Button {
      send(.closeCommand)
    } label: {
      closeLabel
    }
    .keyboardShortcut(.cancelAction)
    .opacity(0)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// What closes the applet on each platform: the swipe on iPhone and iPad, and
/// the title bar button on the Mac.
private struct PlatformClose: ViewModifier {
  let store: StoreOf<AppFeature>
  let name: String
  let isVoiceOverOn: Bool

  func body(content: Content) -> some View {
    #if targetEnvironment(macCatalyst)
      content
        .background {
          TitleBarCloseButton(
            title: String(
              localized: "Close \(name)",
              bundle: .module,
              comment:
                "The File menu item and the Mac's title bar button that close the open applet. The argument is the applet's name."
            )
          ) {
            store.send(.view(.closeCommand))
          }
        }
    #elseif os(iOS)
      // While VoiceOver is on, the bottom edge belongs to iOS.
      content
        .defersSystemGestures(on: isVoiceOverOn ? [] : .bottom)
        .background {
          BottomEdgeSwipe(isEnabled: !isVoiceOverOn) { swipe in
            store.send(.view(.closeSwipeChanged(swipe)))
          } onEnd: { swipe in
            withAnimation(.spring) { _ = store.send(.view(.closeSwipeEnded(swipe))) }
          } onCancel: {
            withAnimation(.spring) { _ = store.send(.view(.closeSwipeCancelled)) }
          }
        }
    #else
      // `swift test` builds the package for the Mac host.
      content
    #endif
  }
}

/// The applet's outline: no clip at rest, and a card with round corners
/// around the applet and its safe area while the swipe goes on.
private struct Card: Shape {
  var isCard: Bool
  var safeArea: EdgeInsets

  func path(in rect: CGRect) -> Path {
    guard isCard else {
      // Far past the edges, so the background under the bars shows too.
      return Path(rect.insetBy(dx: -rect.width, dy: -rect.height))
    }
    let card = CGRect(
      x: rect.minX - safeArea.leading,
      y: rect.minY - safeArea.top,
      width: rect.width + safeArea.leading + safeArea.trailing,
      height: rect.height + safeArea.top + safeArea.bottom
    )
    return Path(roundedRect: card, cornerRadius: 32, style: .continuous)
  }
}

/// The tip that teaches the swipe, at the bottom of the applet.
@ViewAction(for: CloseTipFeature.self)
private struct CloseTip: View {
  let store: StoreOf<CloseTipFeature>
  let name: String

  var body: some View {
    VStack(alignment: .leading, spacing: Spacing.small) {
      Label {
        Text(
          "Swipe up from the bottom to close \(name)",
          bundle: .module,
          comment: "The tip about the swipe that closes an applet. The argument is the applet's name."
        )
        .font(.headline)
      } icon: {
        Image(systemName: "arrow.up.to.line")
      }
      Text(
        "Swipe up again on Orchard's launcher to go to the Home Screen.",
        bundle: .module,
        comment: "The tip about the swipe that closes an applet, under its title."
      )
      .font(.subheadline)
      .foregroundStyle(.secondary)
      Button {
        send(.gotItTapped, animation: .default)
      } label: {
        Text(
          "Got it",
          bundle: .module,
          comment: "The button that hides the tip about the swipe until the next open."
        )
      }
      .buttonStyle(.borderedProminent)
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .padding(Spacing.medium)
    .background(.regularMaterial, in: .rect(cornerRadius: 20))
    .padding(.horizontal, Spacing.medium)
    .padding(.bottom, Spacing.large)
    .transition(.move(edge: .bottom).combined(with: .opacity))
  }
}
