#if os(iOS) && !targetEnvironment(macCatalyst)
  import SwiftUI
  import UIKit

  /// Reports the swipe up from the bottom edge of the window, over everything
  /// in it, also over a sheet that an applet presents.
  ///
  /// A SwiftUI gesture gets no touch that lands on a sheet, because the sheet
  /// covers the view. So the recognizer goes on the window, which every touch
  /// in it passes through. It only reports: the reducer decides what the swipe
  /// does. The view that holds it defers the system's bottom-edge gesture, so
  /// that the first swipe up comes here.
  struct BottomEdgeSwipe: UIViewRepresentable {
    /// When `false`, the swipe belongs to the system, as while VoiceOver is on.
    var isEnabled: Bool
    var onChange: (CloseSwipe) -> Void
    var onEnd: (CloseSwipe) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WindowAttachment {
      let view = WindowAttachment()
      view.isUserInteractionEnabled = false
      view.coordinator = context.coordinator
      return view
    }

    func updateUIView(_ view: WindowAttachment, context: Context) {
      context.coordinator.update(self)
    }

    static func dismantleUIView(_ view: WindowAttachment, coordinator: Coordinator) {
      coordinator.detach()
    }

    /// An empty view that tells the coordinator which window it is in.
    final class WindowAttachment: UIView {
      weak var coordinator: Coordinator?

      override func didMoveToWindow() {
        super.didMoveToWindow()
        coordinator?.attach(to: window)
      }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
      /// How far above the bottom edge a swipe may start, at the least.
      private static let minimumEdgeHeight: CGFloat = 24

      private var swipe: BottomEdgeSwipe?
      private weak var window: UIWindow?
      /// Whether the newest touch landed on the bottom edge.
      private var isOnEdge = false
      private lazy var recognizer: UIPanGestureRecognizer = {
        let recognizer = UIPanGestureRecognizer(target: self, action: #selector(recognizerChanged(_:)))
        recognizer.delegate = self
        recognizer.maximumNumberOfTouches = 1
        // Once it is a swipe, the applet gets no more of its touches.
        recognizer.cancelsTouchesInView = true
        return recognizer
      }()

      func update(_ swipe: BottomEdgeSwipe) {
        self.swipe = swipe
        recognizer.isEnabled = swipe.isEnabled
      }

      func attach(to window: UIWindow?) {
        guard window !== self.window else { return }
        detach()
        guard let window else { return }
        window.addGestureRecognizer(recognizer)
        self.window = window
      }

      func detach() {
        window?.removeGestureRecognizer(recognizer)
        window = nil
      }

      @objc private func recognizerChanged(_ recognizer: UIPanGestureRecognizer) {
        guard let window, let swipe else { return }
        let current = CloseSwipe(
          distance: -recognizer.translation(in: window).y,
          screenHeight: window.bounds.height
        )
        switch recognizer.state {
        case .began, .changed:
          swipe.onChange(current)
        case .ended:
          swipe.onEnd(current)
        case .cancelled, .failed:
          swipe.onCancel()
        default:
          break
        }
      }

      /// Only a touch that lands on the bottom edge.
      func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let window else {
          isOnEdge = false
          return false
        }
        let edgeHeight = max(window.safeAreaInsets.bottom, Self.minimumEdgeHeight)
        isOnEdge = touch.location(in: window).y >= window.bounds.height - edgeHeight
        return isOnEdge
      }

      /// Only a move up.
      func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let window else { return false }
        let velocity = recognizer.velocity(in: window)
        return velocity.y < 0 && abs(velocity.y) > abs(velocity.x)
      }

      /// For a touch on the edge, a scroll view or a drag in the applet waits
      /// for this swipe to fail first, so a swipe from the edge is always
      /// Orchard's. A touch anywhere else makes nothing wait.
      func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
      ) -> Bool {
        isOnEdge && otherGestureRecognizer.view?.window === window
      }
    }
  }
#endif
